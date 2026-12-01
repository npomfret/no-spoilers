# Finish confirmation gives up, leaving "Finish not confirmed" for good

## Problem

A tester reported Qatar 2026 (round 22) still showing the race as "Finish not confirmed" about
20 hours after it ended. FP1 to Qualifying showed Finished. Evidence gathered on 2026-12-01:

- OpenF1 holds the race's `SESSION FINISHED` (session 11428, 2026-11-29T17:27:31.934Z), in
  the same format as FP1–Qualifying, which did confirm. The app's exact queries return 200
  with it. The OpenF1 repository (`br-g/openf1`) holds code, not data, and has no Qatar issue.
- iOS 1.1.6 (10036), macOS 1.1.5 (10032) and TestFlight 1.1.7 (10068) all contain the
  2026-10-10 confirmation fixes.
- `SessionEndConfirmer.pendingSessions` stops at `RaceWeekendResolver.archiveDate`: scheduled
  end + grace + 24h, which for this race was Mon 30 Nov 19:30Z. After that, nothing ever asks
  again and the history row stays "Finish not confirmed" permanently.
- iPhone confirms only while the app is in the foreground. A second phone's log archive
  (not the reporter's) shows the app did not run at all between Sat 12:20Z and Tue 10:02Z, and
  its widget read `confirmedEnds: 0` on Mon 20:18Z. A phone that is not opened in the window
  never confirms anything.
- Why the reporter's phone had not confirmed by 13:16 on Monday is unknown. "No session",
  "no record yet" and HTTP 401 (OpenF1 refuses free queries while any session is live) were
  logged at `.debug`, which the unified log never persists. The Mac app here re-armed hourly
  from Mon 13:31Z to the cutoff and logged neither a confirmation nor an error.

## Decisions

- **Retry every ended, unconfirmed session in the schedule**, not only those on a weekend still
  shown. The schedule feed is one season, so that is the bound.
- **One pass is two OpenF1 requests, whatever the number of pending sessions**: `sessions` for
  the date window spanning them, matched locally by name and nearest start (±2 days), and
  `race_control` filtered to `SessionStatus`/`SESSION FINISHED` since the earliest pending start,
  reduced to the latest finish per session key. Verified against the live API: 131 sessions
  (48 KB) and 14 finishes (3 KB), each in ~0.2 s. OpenF1's records carry more fields than
  that; the client decodes only `session_key`, `session_name`, `date_start` and `date`, and
  never stores or logs a response body. Do not decode further fields without a spoiler-safety
  review. Dropping `session_name` from the URL also removes the encoding hazard
  `OpenF1URLTests` guarded.
- **Cadence:** every 120 s while any pending session's scheduled end is under 6 hours old
  (overruns, red flags, OpenF1's ~30 min publish delay); otherwise one pass per refresh (hourly on
  macOS, on activation and background refresh on iOS). A session that never gets a finish, such
  as a cancelled one, therefore costs two requests per refresh, not per two minutes.
- **iOS background app refresh** (`BGAppRefreshTask` through SwiftUI `.backgroundTask`)
  refreshes the schedule and awaits one confirmation pass. It is requested on entering the
  background and at the end of each run: earliest 15 min ahead while a session that ended under
  6 hours ago is unconfirmed, 1 hour ahead while only older ones are, and otherwise 30 min after
  the next scheduled end — whichever is soonest. Cancelling the background task cancels the
  refresh and the pass it waits on, so a run cannot overrun iOS's ~30 s budget. iOS decides when it actually runs; this narrows the gap
  rather than guaranteeing a time.
- **Every pass records its outcome at `.notice`**: confirmed, no session found, no finish yet,
  refused (401), cancelled, or failed (`.error`), with the session ids involved. Poller
  arming and idling are recorded too. Background runs get their own `background` category.
- `AppLog` stays the static logger this codebase uses everywhere. That departs from the shared
  injected-logger standard; migrating it is separate work.

## Plan

1. `OpenF1Client`: batched `sessionKeys(for:)` and `finishDates(forSessionKeys:since:)`, with
   the URL builders, matching and reduction as pure functions under test.
2. `SessionEndConfirmer`: pending without the archive bound; pass/watch split so a caller can
   await the pass `update` started; cadence and background-check policy as pure functions;
   outcome auditing.
3. `ScheduleStore`: `confirmFinishes()` (await the current pass) and `nextBackgroundCheck`.
4. iOS: owned `ScheduleStore` constructed in `NoSpoilersApp.init`; `.backgroundTask(.appRefresh)`;
   request on entering background; `Info.plist` with `UIBackgroundModes` `fetch` and the
   permitted identifier.
5. Update `docs/guides/important-code.md` schedule data flow.

## Acceptance

- [x] An archived weekend's unconfirmed session is pending:
  `SessionEndConfirmerTests.testAnArchivedWeekendsUnconfirmedFinishIsStillRetried`, and end to end in
  `SessionEndConfirmerPassTests.testOnePassConfirmsEveryPublishedFinishOfAnArchivedWeekendWithTwoRequests`.
- [x] One pass issues at most two requests and confirms every matchable pending session: same test,
  through the injected `FinishLookup` (`OpenF1Client` in the apps).
- [x] Cadence and background-check policy: `SessionEndConfirmerTests` (watch cadence, background
  refresh). Cancellation: `testCancellingTheWaitCancelsThePassAndStoresNothing`.
- [x] Every pass outcome logs at `.notice` or `.error`; only the no-request "nothing to confirm"
  is `.debug`.
- [x] `scripts/verify-core-tests.sh` (199 tests, 0 failures); `verify-ios-build.sh`,
  `verify-mac-build.sh`, `verify-widget-build.sh` succeed. The built iOS `Info.plist` carries
  `BGTaskSchedulerPermittedIdentifiers` and `UIBackgroundModes` `fetch`. The two new URLs, replayed
  against OpenF1 on 2026-12-01, return Qatar's five sessions and their finishes.
- [x] Independent review (five findings, then three low ones, all resolved) and spoiler-safety review
  (no findings; task wording corrected).

## Residual risk

- iOS decides whether background refresh runs at all; a user with Background App Refresh off
  confirms only in the foreground (logged as `finish check request refused`).
- `ScheduleStore.refreshAndConfirmFinishes` cancellation has no unit test: `ScheduleStore` still
  constructs `ScheduleFetcher` and `WidgetCenter` itself.
