import Foundation

public enum RaceWeekendResolver {
    public static func firstActiveWeekend(
        in weekends: [RaceWeekend],
        at now: Date,
        confirmedEndDates: [String: Date]
    ) -> RaceWeekend? {
        sorted(weekends).first { weekend in
            !weekend.allSessions.isEmpty
                && now < archiveDate(of: weekend, confirmedEndDates: confirmedEndDates)
                && firstNonFinishedSession(in: weekend, at: now, confirmedEndDates: confirmedEndDates) != nil
        }
    }

    public static func currentWeekend(
        in weekends: [RaceWeekend],
        at now: Date,
        confirmedEndDates: [String: Date],
        imminentWindow: TimeInterval = 5 * 86_400
    ) -> RaceWeekend? {
        sorted(weekends).first { weekend in
            guard !weekend.allSessions.isEmpty,
                  now < archiveDate(of: weekend, confirmedEndDates: confirmedEndDates),
                  firstNonFinishedSession(in: weekend, at: now, confirmedEndDates: confirmedEndDates) != nil else {
                return false
            }
            guard let firstSession = weekend.allSessions.first else {
                return false
            }
            return firstSession.startsAt <= now || firstSession.startsAt.timeIntervalSince(now) <= imminentWindow
        }
    }

    public static func nextWeekend(after weekend: RaceWeekend, in weekends: [RaceWeekend]) -> RaceWeekend? {
        sorted(weekends).first { $0.round > weekend.round }
    }

    /// The round to tease as "next up" below a weekend: only while that weekend still has a
    /// session to run. Once it is over — or when browsing back to an old round — the teaser would
    /// count down to a date that has already passed.
    public static func nextUpWeekend(
        after weekend: RaceWeekend,
        in weekends: [RaceWeekend],
        at now: Date,
        confirmedEndDates: [String: Date]
    ) -> RaceWeekend? {
        guard firstNonFinishedSession(in: weekend, at: now, confirmedEndDates: confirmedEndDates) != nil else {
            return nil
        }
        return nextWeekend(after: weekend, in: weekends)
    }

    public static func previousWeekend(before weekend: RaceWeekend, in weekends: [RaceWeekend]) -> RaceWeekend? {
        sorted(weekends).last { $0.round < weekend.round }
    }

    /// The weekend an app opens on, and returns to from "Current": a live weekend, else one that
    /// finished in the last day, else the next with a session still to start, else the last one.
    /// Nil only when there are no weekends.
    ///
    /// The iPhone pager and the macOS popover each had their own version of this rule, and they
    /// disagreed out of season: the popover showed an "Off season" card with nothing to browse.
    public static func homeWeekend(
        in weekends: [RaceWeekend],
        at now: Date,
        confirmedEndDates: [String: Date]
    ) -> RaceWeekend? {
        let ordered = sorted(weekends)
        let live = ordered.first { weekend in
            let sessions = weekend.allSessions
            return sessions.indices.contains { index in
                let status = status(for: sessions, index: index, at: now, confirmedEndDates: confirmedEndDates)
                return status == .inProgress
                    || (status == .unconfirmed && now < archiveDate(of: weekend, confirmedEndDates: confirmedEndDates))
            }
        }
        if let live { return live }
        if let finished = ordered.last(where: {
            !$0.allSessions.isEmpty && firstNonFinishedSession(in: $0, at: now, confirmedEndDates: confirmedEndDates) == nil
        }), now.timeIntervalSince(effectiveEndDate(of: finished, confirmedEndDates: confirmedEndDates)) < 24 * 3600 {
            return finished
        }
        if let upcoming = ordered.first(where: { $0.allSessions.contains { $0.startsAt > now } }) {
            return upcoming
        }
        return ordered.last
    }

    /// When a weekend is over: the effective end of its last session.
    ///
    /// Both apps carried their own verbatim copy of this, each returning `.distantPast` for a
    /// weekend with no sessions. Every caller already filters those out, so the sentinel was
    /// unreachable — and had it ever been reached it would have quietly claimed the weekend ended
    /// in the year 1, which reads as "finished" everywhere. A weekend with no sessions is not
    /// something to render around; it is a caller that skipped its filter.
    public static func effectiveEndDate(of weekend: RaceWeekend, confirmedEndDates: [String: Date]) -> Date {
        guard let last = weekend.allSessions.last else {
            preconditionFailure("Round \(weekend.round) has no sessions — filter on allSessions before asking when it ended")
        }
        return SessionResolver.effectiveEndDate(
            for: last,
            nextSession: nil,
            confirmedEndAt: confirmedEndDates[last.id]
        )
    }

    public static func firstNonFinishedSession(
        in weekend: RaceWeekend,
        at now: Date,
        confirmedEndDates: [String: Date]
    ) -> Session? {
        let sessions = weekend.allSessions
        if let index = sessions.indices.last(where: { sessions[$0].startsAt <= now }),
           status(for: sessions, index: index, at: now, confirmedEndDates: confirmedEndDates) != .finished {
            return sessions[index]
        }
        if let upcoming = sessions.first(where: { $0.startsAt > now }) { return upcoming }
        return nil
    }

    /// Calendar expiry keeps old unresolved weekends out of the current view. Archival is not
    /// evidence of completion; historic session rows retain their unconfirmed status.
    public static func archiveDate(of weekend: RaceWeekend, confirmedEndDates: [String: Date]) -> Date {
        guard let last = weekend.allSessions.last else {
            preconditionFailure("A weekend without sessions has no archive date")
        }
        let boundary: Date
        if let confirmed = confirmedEndDates[last.id], confirmed >= last.startsAt {
            boundary = confirmed
        } else {
            boundary = SessionResolver.estimatedEndDate(for: last, nextSession: nil)
        }
        return boundary.addingTimeInterval(24 * 3600)
    }

    private static func sorted(_ weekends: [RaceWeekend]) -> [RaceWeekend] {
        weekends.sorted { $0.round < $1.round }
    }

    private static func status(
        for sessions: [Session],
        index: Int,
        at now: Date,
        confirmedEndDates: [String: Date]
    ) -> SessionStatus {
        let nextSession = index + 1 < sessions.count ? sessions[index + 1] : nil
        return SessionResolver.status(
            for: sessions[index],
            at: now,
            nextSession: nextSession,
            confirmedEndAt: confirmedEndDates[sessions[index].id]
        )
    }
}
