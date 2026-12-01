import XCTest
@testable import NoSpoilersCore

final class RaceWeekendResolverTests: XCTestCase {
    func testFirstActiveWeekendReturnsEarliestWeekendWithUnfinishedSession() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let currentWeekend = makeWeekend(
            round: 1,
            name: "Australian",
            baseStart: now.addingTimeInterval(-3_600)
        )
        let futureWeekend = makeWeekend(
            round: 2,
            name: "Chinese",
            baseStart: now.addingTimeInterval(86_400)
        )

        let resolved = RaceWeekendResolver.firstActiveWeekend(in: [futureWeekend, currentWeekend], at: now, confirmedEndDates: [:])

        XCTAssertEqual(resolved?.round, 1)
    }

    func testCurrentWeekendRequiresStartedOrImminentWeekend() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let distantWeekend = makeWeekend(
            round: 3,
            name: "Japanese",
            baseStart: now.addingTimeInterval(10 * 86_400)
        )

        let resolved = RaceWeekendResolver.currentWeekend(in: [distantWeekend], at: now, confirmedEndDates: [:])

        XCTAssertNil(resolved)
    }

    func testFirstNonFinishedSessionSkipsFinishedSessions() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let finishedPractice = now.addingTimeInterval(-10_800)
        let upcomingQualifying = now.addingTimeInterval(3_600)
        let weekend = RaceWeekend(
            round: 4,
            name: "Miami",
            location: "Miami",
            sessions: [
                .freePractice1: finishedPractice,
                .qualifying: upcomingQualifying
            ]
        )

        let resolved = RaceWeekendResolver.firstNonFinishedSession(in: weekend, at: now,
                                                                  confirmedEndDates: ["4-fp1": finishedPractice.addingTimeInterval(3600)])

        XCTAssertEqual(resolved?.kind, .qualifying)
    }

    func testHomeWeekendPrefersALiveWeekend() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let live = makeWeekend(round: 2, name: "Chinese", baseStart: now.addingTimeInterval(-600))
        let next = makeWeekend(round: 3, name: "Japanese", baseStart: now.addingTimeInterval(7 * 86_400))

        XCTAssertEqual(RaceWeekendResolver.homeWeekend(in: [next, live], at: now, confirmedEndDates: [:])?.round, 2)
    }

    func testHomeWeekendKeepsAWeekendThatFinishedWithinADay() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let finished = makeWeekend(round: 2, name: "Chinese", baseStart: start)
        let next = makeWeekend(round: 3, name: "Japanese", baseStart: start.addingTimeInterval(7 * 86_400))
        let confirmed = confirmedEnds(of: finished)
        let raceEnd = confirmed["2-gp"]!

        XCTAssertEqual(RaceWeekendResolver.homeWeekend(in: [finished, next], at: raceEnd.addingTimeInterval(3_600),
                                                       confirmedEndDates: confirmed)?.round, 2)
        XCTAssertEqual(RaceWeekendResolver.homeWeekend(in: [finished, next], at: raceEnd.addingTimeInterval(25 * 3_600),
                                                       confirmedEndDates: confirmed)?.round, 3)
    }

    func testHomeWeekendOutOfSeasonIsTheLastRound() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = makeWeekend(round: 1, name: "Australian", baseStart: start)
        let last = makeWeekend(round: 2, name: "Chinese", baseStart: start.addingTimeInterval(7 * 86_400))
        let confirmed = confirmedEnds(of: first).merging(confirmedEnds(of: last)) { $1 }

        XCTAssertEqual(RaceWeekendResolver.homeWeekend(in: [last, first], at: start.addingTimeInterval(60 * 86_400),
                                                       confirmedEndDates: confirmed)?.round, 2)
        XCTAssertNil(RaceWeekendResolver.homeWeekend(in: [], at: start, confirmedEndDates: [:]))
    }

    func testHomeWeekendTreatsAnUnconfirmedFinishAsLiveUntilItIsArchived() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let unconfirmed = makeWeekend(round: 2, name: "Chinese", baseStart: start)
        let next = makeWeekend(round: 3, name: "Japanese", baseStart: start.addingTimeInterval(7 * 86_400))
        let raceStart = start.addingTimeInterval(2 * 86_400)

        // Past the race's estimated end with no confirmed finish, inside the archive window.
        XCTAssertEqual(RaceWeekendResolver.homeWeekend(in: [unconfirmed, next], at: raceStart.addingTimeInterval(10 * 3_600),
                                                       confirmedEndDates: [:])?.round, 2)
        // Past the archive window: still unconfirmed, but no longer the weekend to open on.
        XCTAssertEqual(RaceWeekendResolver.homeWeekend(in: [unconfirmed, next], at: raceStart.addingTimeInterval(3 * 86_400),
                                                       confirmedEndDates: [:])?.round, 3)
    }

    func testHomeWeekendPrefersALiveWeekendOverOneThatJustFinished() {
        let now = Date(timeIntervalSince1970: 10_000_000)
        let finished = makeWeekend(round: 1, name: "Australian", baseStart: now.addingTimeInterval(-2 * 86_400 - 7_200))
        let live = makeWeekend(round: 2, name: "Chinese", baseStart: now.addingTimeInterval(-600))

        XCTAssertEqual(RaceWeekendResolver.homeWeekend(in: [finished, live], at: now,
                                                       confirmedEndDates: confirmedEnds(of: finished))?.round, 2)
    }

    func testNextUpWeekendOnlyWhileTheWeekendHasSessionsToRun() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let weekend = makeWeekend(round: 2, name: "Chinese", baseStart: start)
        let next = makeWeekend(round: 3, name: "Japanese", baseStart: start.addingTimeInterval(7 * 86_400))
        let confirmed = confirmedEnds(of: weekend)

        XCTAssertEqual(RaceWeekendResolver.nextUpWeekend(after: weekend, in: [weekend, next], at: start.addingTimeInterval(60),
                                                         confirmedEndDates: confirmed)?.round, 3)
        XCTAssertNil(RaceWeekendResolver.nextUpWeekend(after: weekend, in: [weekend, next], at: start.addingTimeInterval(3 * 86_400),
                                                       confirmedEndDates: confirmed))
    }

    func testPreviousAndNextWeekendStopAtTheEnds() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let weekends = [3, 1, 2].map { makeWeekend(round: $0, name: "R\($0)", baseStart: now) }
        let first = weekends[1], middle = weekends[2], last = weekends[0]

        XCTAssertNil(RaceWeekendResolver.previousWeekend(before: first, in: weekends))
        XCTAssertEqual(RaceWeekendResolver.previousWeekend(before: last, in: weekends)?.round, 2)
        XCTAssertEqual(RaceWeekendResolver.nextWeekend(after: middle, in: weekends)?.round, 3)
        XCTAssertNil(RaceWeekendResolver.nextWeekend(after: last, in: weekends))
    }

    /// Every session confirmed to have ended two hours after it started.
    private func confirmedEnds(of weekend: RaceWeekend) -> [String: Date] {
        Dictionary(uniqueKeysWithValues: weekend.allSessions.map { ($0.id, $0.startsAt.addingTimeInterval(7_200)) })
    }

    private func makeWeekend(round: Int, name: String, baseStart: Date) -> RaceWeekend {
        RaceWeekend(
            round: round,
            name: name,
            location: name,
            sessions: [
                .freePractice1: baseStart,
                .qualifying: baseStart.addingTimeInterval(86_400),
                .race: baseStart.addingTimeInterval(2 * 86_400)
            ]
        )
    }
}
