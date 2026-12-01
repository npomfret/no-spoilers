import Foundation

/// Where confirmed finishes come from. `OpenF1Client` in the apps; an in-memory substitute in
/// tests, which is the whole reason this is a protocol: a pass's outcomes, its request count and
/// its cancellation can only be exercised against something the test controls.
protocol FinishLookup: Sendable {
    /// The provider's key for each session it lists, by `Session.id`. Unlisted sessions are absent.
    func sessionKeys(for sessions: [Session]) async throws -> [String: Int]
    /// The actual end of each key whose finish is published. Unpublished keys are absent.
    func finishDates(forSessionKeys keys: Set<Int>, since: Date) async throws -> [Int: Date]
}

/// Asks OpenF1 for authoritative session end times, including delayed sessions past their estimate.
///
/// The free OpenF1 tier makes `SESSION FINISHED` records available approximately
/// 30 minutes after the actual session end. Once found, the confirmed end date is
/// stored in shared `UserDefaults` (via `appGroupID`) so that extension processes
/// (e.g. the widget) can read it without running a polling loop of their own.
///
/// Usage: call `update(weekends:)` whenever the schedule changes or is refreshed. Each call runs
/// one pass over every ended, unconfirmed session of the schedule, then watches: it retries every
/// two minutes while a session ended recently and wakes again at the next scheduled end. A
/// session that ended long ago is retried once per `update`, which the apps call on every refresh.
/// It cannot keep an iPhone app executing while suspended; iOS background refresh awaits a pass
/// through `awaitCurrentPass()` instead.
@MainActor
public final class SessionEndConfirmer {
    public private(set) var confirmedEndDates: [String: Date] = [:]

    /// Called on the main actor whenever a new confirmed end date is stored.
    ///
    /// **Every surface that can show the old boundary has to be reached from here.** This
    /// forwarded to `objectWillChange` and nothing more until 2026-09-09, so a confirmed end
    /// reached the app's views and never asked WidgetKit to reload: the widget went on saying
    /// *In Progress* until its next timeline entry, which the grace window bounds at 90 minutes
    /// for a race. `ScheduleStore` now reloads timelines here as well. Anything else that caches
    /// a boundary belongs in this callback too, not in a second mechanism beside it.
    var onChange: (() -> Void)?

    private let appGroupID: String?
    private let lookup: any FinishLookup
    /// The pass the latest `update` started. Cancelled by the next `update`, whose schedule
    /// replaces this one's.
    private var currentPass: Task<Void, Never>?
    /// Retries and scheduled-end wake-ups after `currentPass`, for the same schedule.
    private var watchTask: Task<Void, Never>?

    nonisolated private static let storageKey = "no-spoilers.confirmedSessionEndDates"

    // MARK: - Policy

    /// How often a recently ended session is asked about again.
    nonisolated static let retryInterval: TimeInterval = 120
    /// How long after its scheduled end a session counts as recently ended. Covers an overrun
    /// race with a red flag and OpenF1's ~30 minute publish delay. After it, a session is
    /// retried once per refresh rather than every two minutes, so one that never gets a finish,
    /// such as a cancelled one, costs two requests an hour rather than thirty.
    nonisolated static let retryWindow: TimeInterval = 6 * 3600
    /// The earliest iOS should run background refresh while a recent finish is unconfirmed.
    nonisolated static let backgroundRetryDelay: TimeInterval = 15 * 60
    /// The earliest iOS should run background refresh while only old finishes are unconfirmed.
    nonisolated static let backgroundStaleRetryDelay: TimeInterval = 3600
    /// How long after a scheduled end OpenF1's free tier usually has the finish.
    nonisolated static let publishDelay: TimeInterval = 30 * 60

    // MARK: - Init

    init(appGroupID: String?, lookup: any FinishLookup) {
        self.appGroupID = appGroupID
        self.lookup = lookup
        // Restore any previously confirmed end dates from shared storage.
        confirmedEndDates = Self.loadStoredDates(appGroupID: appGroupID)
    }

    // MARK: - Public

    /// Call this whenever the weekend schedule changes or is refreshed. Replaces any pass or
    /// watch started for the previous schedule.
    public func update(weekends: [RaceWeekend]) {
        currentPass?.cancel()
        watchTask?.cancel()
        let pass = Task { await confirm(weekends: weekends) }
        currentPass = pass
        watchTask = Task {
            await pass.value
            await watch(weekends: weekends)
        }
    }

    /// Returns once the latest pass has finished: if an `update` replaces the pass being
    /// awaited, the replacement is awaited too.
    ///
    /// Cancelling the caller cancels the pass. iOS background refresh depends on that: it cancels
    /// its task when its time runs out, and waiting on a `Task`'s value does not by itself pass
    /// cancellation on, so without the handler the lookup would run past the deadline.
    public func awaitCurrentPass() async {
        while let pass = currentPass {
            await withTaskCancellationHandler { await pass.value } onCancel: { pass.cancel() }
            if Task.isCancelled || pass == currentPass { return }
        }
    }

    /// When iOS should next run background refresh to confirm finishes, or `nil` when the
    /// schedule has nothing left to confirm.
    public func nextBackgroundCheck(in weekends: [RaceWeekend], at now: Date) -> Date? {
        Self.nextBackgroundCheck(in: weekends, at: now, confirmedEndDates: confirmedEndDates)
    }

    // MARK: - Widget / extension support

    /// Loads confirmed end dates from shared `UserDefaults` without creating an instance.
    /// Intended for widget extension processes that cannot run a live polling loop.
    public nonisolated static func loadStoredDates(appGroupID: String?) -> [String: Date] {
        (UserDefaults(suiteName: appGroupID) ?? .standard).sessionDates(forKey: storageKey)
    }

    // MARK: - Policy functions

    /// Every ended, unconfirmed session of the schedule.
    ///
    /// Until 2026-10-10 this stopped 24 hours after a session's scheduled end, and until
    /// 2026-12-01 when the session's weekend was archived — 24 hours after the last session's
    /// estimated end. Qatar 2026's race passed that unconfirmed on phones that had not opened the
    /// app, and then said "Finish not confirmed" for good with the finish published. The schedule
    /// feed is one season, which is the bound now: any session it shows is worth confirming.
    nonisolated static func pendingSessions(
        in weekends: [RaceWeekend], at now: Date, confirmedEndDates: [String: Date]
    ) -> [Session] {
        weekends
            .flatMap(\.allSessions)
            .filter { session in
                if let confirmed = confirmedEndDates[session.id], confirmed >= session.startsAt { return false }
                return session.endsAt <= now
            }
            .sorted { $0.startsAt < $1.startsAt }
    }

    nonisolated static func nextScheduledEnd(in sessions: [Session], after now: Date) -> Date? {
        sessions.map(\.endsAt).filter { $0 > now }.min()
    }

    /// Why and when the watch wakes next.
    enum Wake: Equatable {
        /// A recently ended session is still unconfirmed.
        case retry(Date)
        /// A session reaches its scheduled end.
        case scheduledEnd(Date)

        var date: Date {
            switch self {
            case .retry(let date), .scheduledEnd(let date): return date
            }
        }
    }

    /// The watch's next wake-up, or `nil` when only the next refresh can change anything.
    nonisolated static func nextWake(sessions: [Session], pending: [Session], at now: Date) -> Wake? {
        let retry = pending.contains { now.timeIntervalSince($0.endsAt) < retryWindow }
            ? Wake.retry(now.addingTimeInterval(retryInterval)) : nil
        let end = nextScheduledEnd(in: sessions, after: now).map(Wake.scheduledEnd)
        return [retry, end].compactMap { $0 }.min { $0.date < $1.date }
    }

    nonisolated static func nextBackgroundCheck(
        in weekends: [RaceWeekend], at now: Date, confirmedEndDates: [String: Date]
    ) -> Date? {
        let pending = pendingSessions(in: weekends, at: now, confirmedEndDates: confirmedEndDates)
        let retry: Date? = pending.isEmpty ? nil
            : pending.contains { now.timeIntervalSince($0.endsAt) < retryWindow }
                ? now.addingTimeInterval(backgroundRetryDelay)
                : now.addingTimeInterval(backgroundStaleRetryDelay)
        let end = nextScheduledEnd(in: weekends.flatMap(\.allSessions), after: now)
            .map { $0.addingTimeInterval(publishDelay) }
        return [retry, end].compactMap { $0 }.min()
    }

    // MARK: - Private

    private func watch(weekends: [RaceWeekend]) async {
        let sessions = weekends.flatMap(\.allSessions)
        while !Task.isCancelled {
            let now = Date()
            let pending = Self.pendingSessions(in: weekends, at: now, confirmedEndDates: confirmedEndDates)
            guard let wake = Self.nextWake(sessions: sessions, pending: pending, at: now) else {
                AppLog.sessionEnd.notice("watch idle", ["pending": SessionIDs(pending)])
                return
            }
            AppLog.sessionEnd.notice("watch armed", ["wake": wake, "pending": SessionIDs(pending)])
            do {
                try await Task.sleep(for: .seconds(wake.date.timeIntervalSince(now)))
            } catch { return } // Cancellation ends this schedule's watch; the next `update` owns it.
            await confirm(weekends: weekends)
        }
    }

    /// One pass: two requests, whatever the number of pending sessions, and one outcome line.
    private func confirm(weekends: [RaceWeekend]) async {
        let pending = Self.pendingSessions(in: weekends, at: Date(), confirmedEndDates: confirmedEndDates)
        guard let earliest = pending.first else {
            AppLog.sessionEnd.debug("nothing to confirm")
            return
        }
        let ids = SessionIDs(pending)
        do {
            let keys = try await lookup.sessionKeys(for: pending)
            let finishes = try await lookup.finishDates(forSessionKeys: Set(keys.values),
                                                         since: earliest.startsAt)
            try Task.checkCancellation()
            record(pending: pending, keys: keys, finishes: finishes, at: Date())
        } catch where error.isCancellation {
            AppLog.sessionEnd.notice("finish lookup cancelled", ["pending": ids])
        } catch HTTPStatusError.unsuccessful(401) {
            // OpenF1 refuses every unauthenticated query, past sessions included, while any
            // session is live (observed 2026-10-10). Expected, and retried; `.notice` so a trace
            // can tell it from "nothing published yet".
            AppLog.sessionEnd.notice("finish lookup refused", ["status": 401, "pending": ids])
        } catch {
            // The poller retries either way — a transient OpenF1 outage should not abandon a
            // session that is about to be confirmed — but this is the line that says every call
            // is failing rather than that nothing is published yet.
            AppLog.sessionEnd.error("finish lookup failed", ["error": LogValue.error(error), "pending": ids])
        }
    }

    private func record(pending: [Session], keys: [String: Int], finishes: [Int: Date], at now: Date) {
        var confirmed: [String] = []
        var notListed: [Session] = []
        var notPublished: [Session] = []
        for session in pending {
            guard let key = keys[session.id] else { notListed.append(session); continue }
            guard let endDate = finishes[key] else { notPublished.append(session); continue }
            guard endDate >= session.startsAt, endDate <= now else {
                AppLog.sessionEnd.error("finish rejected", ["session": session, "key": key, "endedAt": endDate])
                continue
            }
            confirmedEndDates[session.id] = endDate
            // `.notice`: this is the moment a session stops being "in progress" or "finish not
            // confirmed", which changes what every view and the widget timeline show.
            AppLog.sessionEnd.notice("end confirmed", ["session": session, "key": key, "endedAt": endDate])
            confirmed.append(session.id)
        }
        // A count for what was confirmed: each has its own line above.
        AppLog.sessionEnd.notice("finish lookup complete", [
            "pending": pending.count,
            "confirmed": confirmed.count,
            "notListed": SessionIDs(notListed),
            "notPublished": SessionIDs(notPublished),
        ])
        guard !confirmed.isEmpty else { return }
        persist()
        onChange?()
    }

    private func persist() {
        (UserDefaults(suiteName: appGroupID) ?? .standard)
            .setSessionDates(confirmedEndDates, forKey: Self.storageKey)
    }
}

extension SessionEndConfirmer.Wake: LogRepresentable {
    var logValue: LogValue {
        switch self {
        case .retry(let date): return .object(["reason": "retry", "at": date])
        case .scheduledEnd(let date): return .object(["reason": "scheduled end", "at": date])
        }
    }
}

/// Session ids for a log line: how many, and the first ten.
///
/// A first pass on a new install has a season's worth pending. As a full list that overran
/// `LogLine.byteBudget` on a simulator run on 2026-12-01 and was dropped from the line, so
/// every id list in this file goes through here.
private struct SessionIDs: LogRepresentable {
    static let shown = 10
    let ids: [String]

    init(_ sessions: [Session]) {
        ids = sessions.map(\.id)
    }

    var logValue: LogValue {
        .object(["count": ids.count, "first": Array(ids.prefix(Self.shown))])
    }
}
