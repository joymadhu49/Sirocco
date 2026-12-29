import SwiftUI

/// How hard Sirocco cools, from not at all to flat out. The one choice most people make.
enum CoolingLevel: String, CaseIterable, Identifiable {
    case off, quiet, balanced, cool, max

    var id: String { rawValue }

    init(_ preset: FanPreset) {
        switch preset {
        case .quiet: self = .quiet
        case .balanced: self = .balanced
        case .cool: self = .cool
        }
    }

    var preset: FanPreset? {
        switch self {
        case .quiet: .quiet
        case .balanced: .balanced
        case .cool: .cool
        case .off, .max: nil
        }
    }

    var title: String {
        switch self {
        case .off: "Off"
        case .quiet: "Quiet"
        case .balanced: "Balanced"
        case .cool: "Cool"
        case .max: "Max"
        }
    }

    var symbol: String {
        switch self {
        case .off: "power"
        case .quiet: "leaf.fill"
        case .balanced: "fan.fill"
        case .cool: "snowflake"
        case .max: "wind"
        }
    }

    var color: Color {
        switch self {
        case .off: Theme.gray
        case .quiet: Theme.green
        case .balanced: Theme.teal
        case .cool: Theme.blue
        case .max: Theme.purple
        }
    }

    var note: String {
        switch self {
        case .off: "macOS runs the fans, as if Sirocco were not here."
        case .quiet: "Stays near silent and steps in late, once the chip is properly warm."
        case .balanced: "Starts early and climbs gently. The one for everyday work."
        case .cool: "Keeps the case cool to the touch. You will hear it."
        case .max: "Holds one speed until you change it, on battery too."
        }
    }
}

struct LevelPicker: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            ForEach(CoolingLevel.allCases) { level in
                LevelButton(level: level, selected: model.level == level) { model.select(level) }
            }
        }
        .disabled(!model.controlsEnabled)
        .opacity(model.controlsEnabled ? 1 : 0.45)
    }
}

private struct LevelButton: View {
    let level: CoolingLevel
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: level.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? Color.white : level.color)
                    .frame(height: 18)
                Text(level.title)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : .primary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: selected)
        .help(level.note)
        .accessibilityLabel(level.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var background: Color {
        if selected { return LevelButton.solid(level) }
        return Color.primary.opacity(hovering ? 0.10 : 0.055)
    }

    /// Deep enough for white text in both light and dark.
    private static func solid(_ level: CoolingLevel) -> Color {
        switch level {
        case .off: Color(red: 0.42, green: 0.45, blue: 0.50)
        case .quiet: Color(red: 0.09, green: 0.53, blue: 0.27)
        case .balanced: Color(red: 0.03, green: 0.50, blue: 0.58)
        case .cool: Color(red: 0.12, green: 0.42, blue: 0.90)
        case .max: Color(red: 0.50, green: 0.27, blue: 0.82)
        }
    }
}
