import XCTest
@testable import NoSpoilersCore

/// A confirmation pass end to end, against an in-memory lookup: what it asks, what it stores, and
/// what cancelling it leaves behind.
///
/// Sessions are placed days in the past so every one has ended and none is recent enough for the
/// watch to schedule a retry: each test's confirmer goes idle after its one pass.
@MainActor
final class SessionEndConfirmerPassTests: XCTestCase {
    private let suite = "SessionEndConfirmerPassTests"
    /// Qatar 2026's shape: practice, qualifying and race, all a few days ago.
    private var weekend: RaceWeekend!

    override func setUp() {
        super.setUp()
        // A regressed cancellation path holds a request forever; this turns that hang into a failure.
        executionTimeAllowance = 1
        UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
        // Whole seconds: stored dates round-trip through `timeIntervalSince1970`.
        let raceStart = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 3 * 86_400).rounded())
        weekend = RaceWeekend(round: 22, name: "Qatar", location: "Lusail", sessions: [
            .freePractice1: raceStart.addingTimeInterval(-50 * 3600),
            .qualifying: raceStart.addingTimeInterval(-22 * 3600),
            .race: raceStart,
        ])
    }

    override func tearDown() {
        UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func session(_ kind: SessionKind) -> Session {
        weekend.allSessions.first { $0.kind == kind }!
    }

    private func confirmer(_ lookup: FakeFinishLookup) -> SessionEndConfirmer {
        SessionEndConfirmer(appGroupID: suite, lookup: lookup)
    }

    func testOnePassConfirmsEveryPublishedFinishOfAnArchivedWeekendWithTwoRequests() async {
        // The Qatar regression end to end: an archived weekend, and the race among its sessions.
        let race = session(.race), qualifying = session(.qualifying), practice = session(.freePractice1)
        let raceEnd = race.startsAt.addingTimeInterval(5251)
        let lookup = FakeFinishLookup(
            keys: [race.id: 11428, qualifying.id: 11424],
            finishes: [11428: raceEnd])
        let confirmer = confirmer(lookup)
        var changes = 0
        confirmer.onChange = { changes += 1 }
        XCTAssertEqual(confirmer.confirmedEndDates, [:])
        XCTAssertLessThan(RaceWeekendResolver.archiveDate(of: weekend, confirmedEndDates: [:]), Date())

        confirmer.update(weekends: [weekend])
        await confirmer.awaitCurrentPass()

        XCTAssertEqual(confirmer.confirmedEndDates, [race.id: raceEnd])
        XCTAssertEqual(SessionEndConfirmer.loadStoredDates(appGroupID: suite), [race.id: raceEnd])
        XCTAssertEqual(changes, 1)
        let requests = await lookup.requests
        XCTAssertEqual(requests, 2, "one listing and one finish query for \([practice, qualifying, race].count) sessions")
    }

    func testNothingIsAskedWhenNoSessionHasEnded() async {
        let future = RaceWeekend(round: 23, name: "Abu Dhabi", location: "Yas Marina",
                                 sessions: [.race: Date().addingTimeInterval(3 * 86_400)])
        let lookup = FakeFinishLookup(keys: [:], finishes: [:])
        let confirmer = confirmer(lookup)

        confirmer.update(weekends: [future])
        await confirmer.awaitCurrentPass()

        let requests = await lookup.requests
        XCTAssertEqual(requests, 0)
    }

    func testARefusedLookupStoresNothingAndAsksNoFurther() async {
        let race = session(.race)
        let lookup = FakeFinishLookup(keys: [race.id: 11428], finishes: [11428: race.endsAt],
                                      failure: HTTPStatusError.unsuccessful(401))
        let confirmer = confirmer(lookup)

        confirmer.update(weekends: [weekend])
        await confirmer.awaitCurrentPass()

        XCTAssertEqual(confirmer.confirmedEndDates, [:])
        let requests = await lookup.requests
        XCTAssertEqual(requests, 1)
    }

    func testAFinishBeforeTheSessionStartedIsRejected() async {
        let race = session(.race)
        let lookup = FakeFinishLookup(keys: [race.id: 11428],
                                      finishes: [11428: race.startsAt.addingTimeInterval(-60)])
        let confirmer = confirmer(lookup)

        confirmer.update(weekends: [weekend])
        await confirmer.awaitCurrentPass()

        XCTAssertEqual(confirmer.confirmedEndDates, [:])
    }

    func testCancellingTheWaitCancelsThePassAndStoresNothing() async {
        // iOS background refresh running out of time: the lookup is in flight when the waiting
        // task is cancelled, and the finish it would have returned must not be stored.
        let race = session(.race)
        let lookup = FakeFinishLookup(keys: [race.id: 11428], finishes: [11428: race.endsAt],
                                      holdingFirstRequest: true)
        let confirmer = confirmer(lookup)
        confirmer.update(weekends: [weekend])
        await lookup.waitUntilHolding()

        let waiting = Task { await confirmer.awaitCurrentPass() }
        waiting.cancel()
        await waiting.value

        XCTAssertEqual(confirmer.confirmedEndDates, [:])
        let requests = await lookup.requests
        XCTAssertEqual(requests, 1, "the finish query is never sent once the listing was cancelled")
    }
}

/// An in-memory `FinishLookup` that counts requests and, like `URLSession`, ends a held request
/// with an error when its task is cancelled.
private actor FakeFinishLookup: FinishLookup {
    private let keys: [String: Int]
    private let finishes: [Int: Date]
    private let failure: (any Error)?
    private var holdNext: Bool
    private var held: CheckedContinuation<Void, any Error>?
    private var holdWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var requests = 0

    init(keys: [String: Int], finishes: [Int: Date], failure: (any Error)? = nil,
         holdingFirstRequest: Bool = false) {
        self.keys = keys
        self.finishes = finishes
        self.failure = failure
        self.holdNext = holdingFirstRequest
    }

    func sessionKeys(for sessions: [Session]) async throws -> [String: Int] {
        requests += 1
        if holdNext {
            holdNext = false
            try await hold()
        }
        if let failure { throw failure }
        let ids = Set(sessions.map(\.id))
        return keys.filter { ids.contains($0.key) }
    }

    func finishDates(forSessionKeys keys: Set<Int>, since: Date) async throws -> [Int: Date] {
        requests += 1
        try Task.checkCancellation()
        if let failure { throw failure }
        return finishes.filter { keys.contains($0.key) }
    }

    /// Returns once a request is being held.
    func waitUntilHolding() async {
        if held != nil { return }
        await withCheckedContinuation { holdWaiters.append($0) }
    }

    private func hold() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                held = continuation
                holdWaiters.forEach { $0.resume() }
                holdWaiters = []
            }
        } onCancel: {
            Task { await self.cancelHold() }
        }
    }

    private func cancelHold() {
        held?.resume(throwing: CancellationError())
        held = nil
    }
}
