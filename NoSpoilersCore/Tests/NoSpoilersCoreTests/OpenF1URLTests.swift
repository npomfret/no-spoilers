import XCTest
@testable import NoSpoilersCore

/// The two OpenF1 URLs, pinned character for character.
///
/// A wrong URL here does not fail — OpenF1 answers a malformed query exactly as it answers an
/// empty one, and the poller answers both by coming back in two minutes. No amount of logging
/// separates those, so the separation has to happen at build time. This file is that.
///
/// It is not hypothetical. Until 2026-08-17 `session_name` went out double-encoded, because
/// `URL(string:)` re-encodes an already-encoded string when the rest of it is not a valid URL —
/// and the bare `>` in OpenF1's filter syntax made it not valid. Every multi-word name was sent
/// as `Practice%25201`, so **session-end confirmation had never worked for FP1, FP2, FP3 or
/// Sprint Qualifying**, silently, for as long as the feature had existed.
final class OpenF1URLTests: XCTestCase {

    /// 2026-08-17T13:00:00Z.
    private let startsAt = Date(timeIntervalSince1970: 1_786_971_600)

    func testTheSessionListAsksForEveryNameInTheWindow() throws {
        // Names are matched locally, so none is sent: the double-encoding this file was written
        // for cannot reach a session name any more.
        let url = try OpenF1Client.sessionsURL(from: startsAt.addingTimeInterval(-2 * 86_400),
                                               to: startsAt.addingTimeInterval(2 * 86_400))

        XCTAssertEqual(url.absoluteString,
                       "https://api.openf1.org/v1/sessions"
                       + "?date_start%3E=2026-08-15T13:00:00Z"
                       + "&date_start%3C=2026-08-19T13:00:00Z")
    }

    func testAURLFoundationWouldRewriteIsRefusedRatherThanSent() {
        // The exact string the old code built, and the reason the bug was invisible: Foundation
        // accepts it and quietly returns something else. Since the builders above can no longer
        // produce one, the guard is asserted directly.
        let rewritten = "https://api.openf1.org/v1/sessions"
            + "?session_name=Sprint%20Qualifying"
            + "&date_start>=2026-08-17T12:45:00Z"

        XCTAssertNotNil(URL(string: rewritten), "precondition: Foundation accepts it — that is the trap")
        XCTAssertThrowsError(try OpenF1Client.url(rewritten)) { error in
            XCTAssertEqual(error as? OpenF1Error, .malformedURL(rewritten))
        }
    }

    func testAnAlreadyEncodedURLPassesThroughUntouched() throws {
        let clean = "https://api.openf1.org/v1/sessions?session_name=Sprint%20Qualifying"

        XCTAssertEqual(try OpenF1Client.url(clean).absoluteString, clean)
    }

    func testTheEndConfirmationAsksOnlyForSessionFinishedRecords() throws {
        let url = try OpenF1Client.sessionFinishedURL(since: startsAt)

        XCTAssertEqual(url.absoluteString,
                       "https://api.openf1.org/v1/race_control"
                       + "?category=SessionStatus"
                       + "&message=SESSION%20FINISHED"
                       + "&date%3E=2026-08-17T13:00:00Z")
    }
}
