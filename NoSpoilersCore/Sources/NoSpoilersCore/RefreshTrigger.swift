import Foundation

/// What asked `ScheduleStore` to refresh. Logged with every request, so a trace says why the app
/// went to the network, or why it did not.
public enum RefreshTrigger: String, Sendable {
    /// `ScheduleStore` was constructed: the process started.
    case launch
    /// The iOS main view appeared.
    case appeared
    /// The person pulled to refresh.
    case pull
    /// The iOS scene became active.
    case foreground
    /// A periodic timer fired: hourly on macOS, session-paced on iOS.
    case timer
    /// The macOS popover opened.
    case popover
    /// iOS background app refresh woke the app.
    case background
}

extension RefreshTrigger: LogRepresentable {
    public var logValue: LogValue { .text(rawValue) }
}
