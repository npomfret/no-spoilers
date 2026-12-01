import SwiftUI

/// Returns to the current race weekend after browsing away from it. Shown by the caller only
/// while another weekend is on screen.
public struct NoSpoilersCurrentWeekendButton: View {
    private let decemberNight: Bool
    private let action: () -> Void

    public init(decemberNight: Bool, action: @escaping () -> Void) {
        self.decemberNight = decemberNight
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: Theme.Icon.currentWeekend)
                    .font(.caption2)
                Text(Strings.Navigation.currentWeekend)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(Theme.Palette.textSecondary(decemberNight: decemberNight))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Strings.Navigation.jumpToCurrentWeekend)
        .help(Text(Strings.Navigation.jumpToCurrentWeekend))
    }
}

/// Steps one race weekend back or forward. The caller disables it at either end of the season.
/// The matching arrow key presses it. Its tooltip shows on hover; macOS has no focus tooltips.
public struct NoSpoilersWeekendStepButton: View {
    public enum Direction {
        case previous
        case next
    }

    private let direction: Direction
    private let decemberNight: Bool
    private let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection

    public init(_ direction: Direction, decemberNight: Bool, action: @escaping () -> Void) {
        self.direction = direction
        self.decemberNight = decemberNight
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: direction == .previous ? Theme.Icon.previousWeekend : Theme.Icon.nextWeekend)
                .font(Theme.WeekendStep.glyph)
                .foregroundStyle(Theme.Palette.textSecondary(decemberNight: decemberNight))
                .opacity(isEnabled ? 1 : Theme.WeekendStep.disabledOpacity)
                .frame(width: Theme.WeekendStep.hitSize, height: Theme.WeekendStep.hitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(arrowKey, modifiers: [])
        .accessibilityLabel(label)
        .help(Text(label))
    }

    /// The arrow key that points the same way as the chevron, which mirrors in right-to-left
    /// layouts. Only reaches the button once the popover has keyboard focus (after a click in it).
    private var arrowKey: KeyEquivalent {
        let pointsLeft = (direction == .previous) == (layoutDirection == .leftToRight)
        return pointsLeft ? .leftArrow : .rightArrow
    }

    private var label: LocalizedStringKey {
        direction == .previous ? Strings.Navigation.previousWeekend : Strings.Navigation.nextWeekend
    }
}
