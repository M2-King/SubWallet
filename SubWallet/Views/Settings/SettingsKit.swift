import SwiftUI

// Building blocks shared by the Settings screen and its pages.

/// Section title above a settings card.
struct SettingsHeader: View {
    let title: LocalizedStringKey
    var first = false

    init(_ title: LocalizedStringKey, first: Bool = false) {
        self.title = title
        self.first = first
    }

    var body: some View {
        Text(title)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 32)
            .padding(.top, first ? 12 : 28)
            .padding(.bottom, 8)
    }
}

/// Small print under a settings card.
struct SettingsFootnote: View {
    let text: Text

    init(_ key: LocalizedStringKey) { text = Text(key) }
    init(verbatim string: String) { text = Text(verbatim: string) }

    var body: some View {
        text
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 32)
            .padding(.top, 7)
    }
}

/// Rounded card holding rows.
struct SettingsCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let content: Content

    init(@ViewBuilder _ content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
    }
}

/// The coloured square in front of a row.
struct SettingsIcon: View {
    let symbol: String
    let hex: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .background(Color(hex: hex), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.tertiary)
    }
}

/// One row: icon, title and whatever sits on the right.
struct SettingsRow<Trailing: View>: View {
    let symbol: String
    let hex: String
    let title: LocalizedStringKey
    var first = false
    let trailing: Trailing

    init(_ symbol: String, _ hex: String, _ title: LocalizedStringKey, first: Bool = false,
         @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol
        self.hex = hex
        self.title = title
        self.first = first
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 14) {
            SettingsIcon(symbol: symbol, hex: hex)
            HStack(spacing: 8) {
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                trailing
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
}

extension SettingsRow where Trailing == EmptyView {
    init(_ symbol: String, _ hex: String, _ title: LocalizedStringKey, first: Bool = false) {
        self.init(symbol, hex, title, first: first) { EmptyView() }
    }
}

/// A tappable row: an action in the accent colour, or a destructive one in red.
struct SettingsActionRow: View {
    @Environment(\.colorScheme) private var scheme
    let symbol: String
    let hex: String
    let title: LocalizedStringKey
    var first = false
    var destructive = false
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRow(symbol, hex, title, first: first) {
                if busy { ProgressView().controlSize(.small) }
            }
            .foregroundStyle(destructive ? Theme.danger(scheme) : Theme.accent(scheme))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

/// A row that opens a page, showing a short summary on the right.
struct SettingsLinkRow: View {
    let symbol: String
    let hex: String
    let title: LocalizedStringKey
    let value: String
    var first = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRow(symbol, hex, title, first: first) {
                Text(value)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                SettingsChevron()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Sheet scaffold for one settings page.
struct SettingsPage<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let title: LocalizedStringKey
    let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .frame(maxWidth: 640, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 40)
            }
            .background(Theme.groupedBackground(scheme))
            .navigationTitle(Text(title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}
