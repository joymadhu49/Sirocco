import SwiftUI

/// Sirocco follows the system's light or dark look and keeps its chrome neutral. Colour belongs
/// to the readings: each has one, and it is the same in the sidebar, the charts and the popover.
enum Theme {
    static let teal = adaptive(light: (0.04, 0.56, 0.64), dark: (0.36, 0.80, 0.87))
    static let orange = adaptive(light: (0.88, 0.43, 0.04), dark: (1.0, 0.64, 0.30))
    static let blue = adaptive(light: (0.12, 0.43, 0.93), dark: (0.38, 0.66, 1.0))
    static let green = adaptive(light: (0.10, 0.60, 0.30), dark: (0.32, 0.82, 0.50))
    static let purple = adaptive(light: (0.53, 0.28, 0.85), dark: (0.74, 0.57, 1.0))
    static let red = adaptive(light: (0.85, 0.20, 0.25), dark: (1.0, 0.45, 0.46))
    static let gray = Color.secondary

    static let page = adaptive(light: (1, 1, 1), dark: (0.115, 0.118, 0.125))
    static let card = adaptive(light: (1, 1, 1), dark: (0.150, 0.154, 0.163))
    static let line = Color.primary.opacity(0.09)
    static let fill = Color.primary.opacity(0.055)

    private static func adaptive(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

/// A titled group on the page.
struct Card<Content: View, Trailing: View>: View {
    let title: String?
    let trailing: Trailing
    let content: Content

    init(_ title: String? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                HStack {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    trailing
                }
                .frame(minHeight: 20)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }
}

/// A label on the left, its control or value on the right.
struct Row<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .frame(minHeight: 24)
    }
}

struct ToggleRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Row(title: title, detail: detail) {
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
