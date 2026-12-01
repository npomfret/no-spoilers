import XCTest
@testable import NoSpoilersCore

/// How one batched OpenF1 answer is turned into confirmed finishes for many sessions.
///
/// The fixtures are trimmed copies of what OpenF1 returned for Qatar 2026 on 2026-12-01: session
/// identity and timing, and `SESSION FINISHED` records reduced to their key and time.
final class OpenF1MatchingTests: XCTestCase {

    /// Qatar 2026 race, 2026-11-29T16:00:00Z.
    private let raceStart = Date(timeIntervalSince1970: 1_795_968_000)

    private func session(_ kind: SessionKind, startsAt: Date) -> Session {
        Session(round: 22, grandPrixName: "Qatar Grand Prix", location: "Lusail", kind: kind, startsAt: startsAt)
    }

    private func listed(_ json: String) throws -> [OF1Session] {
        try OpenF1Client.decode(Data(json.utf8))
    }

    func testEachSessionTakesItsNamesakeFromOneListing() throws {
        let race = session(.race, startsAt: raceStart)
        let qualifying = session(.qualifying, startsAt: raceStart.addingTimeInterval(-22 * 3600))
        let sessions = try listed("""
            [{"session_key":11424,"session_name":"Qualifying","date_start":"2026-11-28T18:00:00+00:00"},
             {"session_key":11428,"session_name":"Race","date_start":"2026-11-29T16:00:00+00:00"}]
            """)

        XCTAssertEqual(OpenF1Client.sessionKeys(for: [qualifying, race], in: sessions),
                       [qualifying.id: 11424, race.id: 11428])
    }

    func testTheNearestNamesakeInsideTheWindowWins() throws {
        // Both inside ±2 days, and the farther one listed first, so taking the first or the last
        // candidate instead of the nearest would fail.
        let race = session(.race, startsAt: raceStart)
        let sessions = try listed("""
            [{"session_key":90001,"session_name":"Race","date_start":"2026-11-30T22:00:00+00:00"},
             {"session_key":11428,"session_name":"Race","date_start":"2026-11-29T16:30:00+00:00"},
             {"session_key":90002,"session_name":"Race","date_start":"2026-11-28T04:00:00+00:00"}]
            """)

        XCTAssertEqual(OpenF1Client.sessionKeys(for: [race], in: sessions), [race.id: 11428])
    }

    func testANamesakeOutsideTheWindowIsNotTheSameSession() throws {
        let race = session(.race, startsAt: raceStart)
        let sessions = try listed("""
            [{"session_key":11420,"session_name":"Race","date_start":"2026-11-22T04:00:00+00:00"}]
            """)

        XCTAssertEqual(OpenF1Client.sessionKeys(for: [race], in: sessions), [:])
    }

    func testTheLatestFinishOfEachRequestedSessionIsItsEnd() throws {
        // Qualifying has one SESSION FINISHED per phase; OpenF1 sends six fractional digits.
        let events: [OF1RaceControl] = try OpenF1Client.decode(Data("""
            [{"session_key":11424,"date":"2026-11-28T18:18:00.298000+00:00"},
             {"session_key":11424,"date":"2026-11-28T19:00:00.144000+00:00"},
             {"session_key":11428,"date":"2026-11-29T17:27:31.934000+00:00"},
             {"session_key":11413,"date":"2026-11-20T01:30:00.237000+00:00"}]
            """.utf8))

        let finishes = OpenF1Client.latestFinish(in: events, forSessionKeys: [11424, 11428])

        XCTAssertEqual(Set(finishes.keys), [11424, 11428])
        XCTAssertEqual(finishes[11424]!.timeIntervalSince1970, 1_795_892_400.144, accuracy: 0.001)
        XCTAssertEqual(finishes[11428]!.timeIntervalSince1970, 1_795_973_251.934, accuracy: 0.001)
    }
}
