import Foundation

/// Stateless client for the OpenF1 public REST API.
///
/// Historical data (sessions that ended >30 min ago) is free with no authentication.
/// Real-time data requires a paid subscription, which this client does not use.
///
/// ## Why these methods throw *and* can leave a session out
///
/// There are two entirely different "no answer" here and the caller has to tell them apart.
///
/// - **Absent from the result — the query worked and OpenF1 has nothing yet.** Completely ordinary: the free tier
///   publishes `SESSION FINISHED` roughly 30 minutes late, which is the whole reason
///   `SessionEndConfirmer` polls at all. Nothing is wrong and nothing needs saying loudly.
/// - **A throw — the query did not work.** Network down, non-2xx status, schema changed.
///
/// Both used to be the same `nil`, produced by a `guard` chain of four `try?`s that also
/// discarded the `URLResponse`. The poller reacts to `nil` by coming back in two minutes, so a
/// dead OpenF1 and a session that finished ninety seconds ago were the same silent retry,
/// forever. Distinguishing them is the entire point of this shape.
///
/// This is `throws` rather than a `Result` or a bespoke enum because `throws` is how every other
/// failure in this package is already spelled — `ScheduleFetcher.fetch()`, `ScheduleCache.load`,
/// `ScheduleCache.save` — and one error style per package is worth more than a marginally
/// prettier call site.
struct OpenF1Client: FinishLookup {
    private static let base = "https://api.openf1.org/v1"

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            let fmt = ISO8601DateFormatter()
            fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fmt.date(from: s) { return date }
            fmt.formatOptions = [.withInternetDateTime]
            if let date = fmt.date(from: s) { return date }
            throw DecodingError.dataCorruptedError(
                in: c, debugDescription: "Cannot parse OpenF1 date: \(s)")
        }
        return d
    }()

    // MARK: - Public interface
    //
    // Both lookups are batched: one request answers every pending session, however many there
    // are. Until 2026-12-01 each session cost two requests of its own, which is why confirmation
    // was only affordable for the weekend on screen — and why Qatar 2026's race, unconfirmed when
    // its weekend was archived, stayed "Finish not confirmed" for good.

    /// The OpenF1 `session_key` of each calendar session OpenF1 lists, keyed by `Session.id`.
    /// A session OpenF1 does not list yet is absent, which for one that has only just started is
    /// the normal answer.
    ///
    /// Throws if the lookup could not be made: see the note on the type.
    func sessionKeys(for sessions: [Session]) async throws -> [String: Int] {
        guard let earliest = sessions.map(\.startsAt).min(),
              let latest = sessions.map(\.startsAt).max() else { return [:] }
        let listed: [OF1Session] = try await get(Self.sessionsURL(
            from: earliest.addingTimeInterval(-Self.sessionLookupWindow),
            to: latest.addingTimeInterval(Self.sessionLookupWindow)))
        return Self.sessionKeys(for: sessions, in: listed)
    }

    /// The actual end of each of `keys` that OpenF1 has published, by session key. A key with no
    /// `SESSION FINISHED` record yet is absent: the free historical tier publishes it roughly 30
    /// minutes after the session ends.
    ///
    /// Throws if the lookup could not be made: see the note on the type.
    func finishDates(forSessionKeys keys: Set<Int>, since: Date) async throws -> [Int: Date] {
        guard !keys.isEmpty else { return [:] }
        let events: [OF1RaceControl] = try await get(Self.sessionFinishedURL(since: since))
        return Self.latestFinish(in: events, forSessionKeys: keys)
    }

    // MARK: - Matching

    /// The name identifies the session within a weekend; the window only has to pick the
    /// weekend. It was ±15 minutes until 2026-10-10, when the schedule feed had Singapore
    /// qualifying at 13:00Z and OpenF1 had it at 13:30Z: no key was ever found, so the session
    /// stayed "Finish not confirmed" while OpenF1 held its finish. Two days either side absorbs a
    /// feed disagreement or a postponement and still cannot reach the same session a week away on
    /// a back-to-back weekend.
    static let sessionLookupWindow: TimeInterval = 2 * 86_400

    /// Each session's nearest OpenF1 namesake within `sessionLookupWindow` of its scheduled start.
    static func sessionKeys(for sessions: [Session], in listed: [OF1Session]) -> [String: Int] {
        var keys: [String: Int] = [:]
        for session in sessions {
            let candidates = listed.filter {
                $0.sessionName == session.kind.openF1SessionName
                    && abs($0.dateStart.timeIntervalSince(session.startsAt)) <= sessionLookupWindow
            }
            let nearest = candidates.min {
                abs($0.dateStart.timeIntervalSince(session.startsAt))
                    < abs($1.dateStart.timeIntervalSince(session.startsAt))
            }
            if let nearest { keys[session.id] = nearest.sessionKey }
        }
        return keys
    }

    /// The latest `SESSION FINISHED` of each requested key. Qualifying has one per phase.
    static func latestFinish(in events: [OF1RaceControl], forSessionKeys keys: Set<Int>) -> [Int: Date] {
        events.filter { keys.contains($0.sessionKey) }
            .reduce(into: [:]) { latest, event in
                latest[event.sessionKey] = max(latest[event.sessionKey] ?? event.date, event.date)
            }
    }

    // MARK: - URLs
    //
    // Built as strings and exposed to tests, rather than assembled inline where nothing could see
    // them. OpenF1 filters by putting the comparison into the query *name* — `date_start>=...` —
    // which `URLComponents` cannot express, so these are assembled by hand and **written already
    // percent-encoded**, `%3E` and `%3C` included.
    //
    // That is not decoration. `URL(string:)` runs an encoding fixup over any string that is not
    // already a valid URL, and a bare `>` makes it not valid — so the fixup ran, and it re-encoded
    // the `%` of an already-encoded space into `%25`. Every multi-word session name went out as
    // `Practice%25201`, which OpenF1 answers with "no results", which this client reported as "not
    // published yet". **Session-end confirmation had never once worked for FP1, FP2, FP3 or Sprint
    // Qualifying**, and could not: the failure was identical to the ordinary answer. Session names
    // are now matched locally and never sent, but the dates still need the filter syntax.
    //
    // Writing the encoding out in full means the fixup has nothing to do, which `url(_:)` then
    // enforces outright.

    /// Every session starting inside the window, of any name.
    static func sessionsURL(from: Date, to: Date) throws -> URL {
        try url("\(base)/sessions"
            + "?date_start%3E=\(timestamp(from))"
            + "&date_start%3C=\(timestamp(to))")
    }

    /// Only `SESSION FINISHED` records, which carry a session key and a time and nothing else
    /// that matters here: no other race-control message is ever requested.
    static func sessionFinishedURL(since: Date) throws -> URL {
        try url("\(base)/race_control"
            + "?category=SessionStatus"
            + "&message=SESSION%20FINISHED"
            + "&date%3E=\(timestamp(since))")
    }

    private static func timestamp(_ date: Date) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        return fmt.string(from: date)
    }

    /// Refuses a URL that Foundation would rewrite on the way through.
    ///
    /// The equality check is the guard against the double-encoding above ever returning. Anything
    /// `URL(string:)` alters is a query we did not write and cannot reason about — and because
    /// OpenF1 answers a malformed query the same way it answers an empty one, sending it would
    /// fail invisibly. Refusing loudly is the only version of this that can be noticed.
    /// Not `private`, so `OpenF1URLTests` can hand it the string that caused the bug. The two
    /// builders above cannot produce one any more, which is exactly why the guard needs its own
    /// test rather than an indirect one.
    static func url(_ string: String) throws -> URL {
        guard let url = URL(string: string), url.absoluteString == string else {
            throw OpenF1Error.malformedURL(string)
        }
        return url
    }

    // MARK: - Private

    private func get<T: Decodable>(_ url: URL) async throws -> [T] {
        let (data, response) = try await HTTPSession.shared.data(from: url)
        // **OpenF1 answers an empty result set with 404 and `{"detail":"No results found."}`**,
        // not with 200 and `[]`. Verified against the live API on 2026-08-17. That is the ordinary
        // answer for a session whose record is not published yet — it is what every poll gets for
        // the first ~30 minutes — so it is emptiness and not a failure, and putting it through
        // `requireSuccess` would log the most routine case in the feature at `.error`.
        //
        // A mistyped path would also 404 and would also read as empty. `OpenF1URLTests` is what
        // covers that instead, at build time, where it can actually be told apart.
        if let http = response as? HTTPURLResponse, http.statusCode == 404 { return [] }
        try response.requireSuccess()
        return try Self.decode(data)
    }

    static func decode<T: Decodable>(_ data: Data) throws -> [T] {
        try decoder.decode([T].self, from: data)
    }
}

enum OpenF1Error: Error, Equatable {
    /// Foundation would have rewritten this URL. See `url(_:)`.
    case malformedURL(String)
}

// MARK: - Decodable types
//
// Only the fields this client reads. Anything else OpenF1 sends is ignored by the decoder and
// never reaches the app.

struct OF1Session: Decodable, Equatable {
    let sessionKey: Int
    let sessionName: String
    let dateStart: Date
    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key", sessionName = "session_name", dateStart = "date_start"
    }
}

struct OF1RaceControl: Decodable, Equatable {
    let sessionKey: Int
    let date: Date
    enum CodingKeys: String, CodingKey { case sessionKey = "session_key", date }
}
