import Foundation

/// The one `URLSession` every request in this app goes through.
///
/// There were two policies: `ScheduleFetcher` configured its own session and
/// wrote down why, while `OpenF1Client` used `URLSession.shared` and inherited
/// whatever Apple ships — measured on macOS 26.5 as `timeoutIntervalForRequest 60`,
/// `timeoutIntervalForResource 604800` (seven days).
///
/// ## Ephemeral, not `.shared`
///
/// `ScheduleFetcher` runs inside the widget extension as well as the apps, and Apple advises
/// against `.shared` in extension contexts. Losing the URL cache costs nothing here: `ScheduleCache`
/// is the caching layer for the schedule, and `OpenF1Client` does not want a cached
/// answer — a stale "record not published yet" is precisely the wrong
/// reply. Ephemeral also drops the process-wide cookie storage, which none of these hosts uses.
///
/// ## The timeouts
///
/// `timeoutIntervalForRequest` is an **idle** timeout — the wait for the next piece of data, reset
/// each time some arrives — not a budget for the whole request. `timeoutIntervalForResource` is the
/// total. Eight seconds of silence is therefore a much weaker bound than it looks.
///
/// Eight comes from the widget: a widget stuck waiting on a hung request shows the redacted
/// placeholder — grey bars — for as long as it waits, so `ScheduleFetcher` has always bounded
/// itself there.
///
/// It is applied to OpenF1 on evidence rather than by eye. Requests measured on
/// 2026-08-17 came back in **0.05–0.50s** end to end, the slowest being OpenF1 at
/// 0.49s — sixteen times inside the bound. That is one moment on one network and says nothing about
/// the tail, which is why the number is loose rather than tight: it is set to catch a hang, not to
/// police latency.
///
/// The bound matters most to iOS background refresh, which has roughly 30 seconds for a schedule
/// fetch and a `SessionEndConfirmer` pass — two OpenF1 requests, one after the other — and is
/// cancelled when that runs out. Under `.shared` one hung request could take the whole budget. It
/// also keeps the confirmer's two-minute retry a two-minute retry when the network is bad: a lookup
/// that times out costs one retry, where a cycle that silently doubles costs the feature.
///
/// ## If a site needs different numbers
///
/// Build a session there and say why. Overriding this is a decision; inheriting Apple's defaults
/// by omission is not.
///
/// ## The argument against converging, recorded
///
/// `URLSession.shared` pools connections across the process, and a separate session means a
/// separate pool. Here that is worth nothing: the call sites talk to two different hosts
/// (`raw.githubusercontent.com`, `api.openf1.org`) and neither could reuse
/// another's connection.
public enum HTTPSession {
    public static let shared: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration)
    }()
}

extension Error {
    /// The caller's task was cancelled: Swift's own `CancellationError`, or the `URLError` a
    /// cancelled `URLSession` request ends with. An outcome to record at `.notice`, never a failure.
    var isCancellation: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }
}
