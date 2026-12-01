# Audit every action, event and failure

## Problem

Diagnosing the Qatar 2026 "Finish not confirmed" report (task 10) stalled because the app's
persisted log could not say what happened: confirmation outcomes were `.debug` (never persisted),
nothing recorded when the app came to the foreground or which trigger started a refresh, and
nothing recorded what the user did. The goal is a full audit history: every user action, lifecycle
event, state change and failure, persisted (`.notice`/`.error`) through `AppLog`, so a collected
log archive (`log collect --device`) can reconstruct a session without a debugger attached.

Rules that already apply and stay: one `AppLog` channel per concern, fixed `StaticString` labels
with JSON fields (`LogChannel`), schedule identity and timing only (spoiler rule), `.debug` only
for high-volume derivable trace.

## Inventory (2026-12-01)

Audited already: launch (`launch`), schedule fetch (`schedule`), App Group cache (`cache`), refresh
outcome and widget reloads (`store`), widget timelines and install check (`widget`), finish
confirmation (`session-end`, task 10), background refresh (`background`, task 10), alerts
(`alerts`), Live Activities (`activity`), intents (`intents`), launch problems.

Gaps, by source:

| # | What | Where | Today |
|---|------|-------|-------|
| 1 | iOS scene phase changes (active, inactive, background) | `NoSpoilersApp` | not logged |
| 2 | macOS popover shown / closed | `NoSpoilersMacApp` (`NSPopoverDelegate`) | not logged |
| 3 | Which trigger started a refresh (launch, foreground, timer, popover, background) and whether it joined one in flight | `ScheduleStore.refresh` and its callers in both `ContentView`s, `NoSpoilersMacApp`, `BackgroundFinishCheck` | not logged |
| 4 | Weekend shown: paging, "current weekend" and step buttons | iOS `ContentView.selectedWeekendIndex`, Mac `ContentView.selectedRound` | not logged |
| 5 | Sheets opened and closed: About, Help, Settings, launch-problem detail | both `ContentView`s, `LaunchProblemBanner` | not logged |
| 6 | Alert settings changed: remind before start, lead time, safe-to-watch, groups | `SessionAlertSettingsRows` | only the resulting reschedule is logged |
| 7 | macOS menu-bar display toggles and launch at login | Mac `ContentView` settings | not logged |
| 8 | Links and system settings opened (website, About links, notification settings) | `AboutView`, Mac `ContentView`, `SettingsView`, `SessionAlertSettingsRows` | not logged |
| 9 | Widget-install card dismissed | `WidgetInstall` | not logged |
| 10 | Launch at login register/unregister failure | Mac `ContentView` (`try? SMAppService…`) | **error discarded** |
| 11 | Cache fallback read failure after a failed refresh | `ScheduleStore.performRefresh` (`try? cache.load`) | **error discarded** |
| 12 | Error detail: type, domain, code and underlying-error chain | `LogValue.error` | flattened to `String(describing:)` |
| 13 | macOS Quit, termination, system sleep and wake | Mac `ContentView` quit button, `AppDelegate` | not logged (found in review) |
| 14 | Notification presented in the foreground, or tapped to open the app | `SessionAlertScheduler` delegate | not logged (found in review) |
| 15 | Launch-at-login outcome (`requiresApproval` leaves the switch off) | Mac `ContentView` | request logged, not the status (found in review) |
| 16 | Whether a link or system-settings open actually worked | `AboutView`, Mac `ContentView`, iOS `SettingsView` | not observed (found in review) |

Not audited, deliberately: sharing the launch-problem report. `ShareLink` exposes no completion
or tap hook; recording it would mean replacing it with a hand-built share sheet, which is not
worth it for a screen that only appears after a failed launch.

## Plan

1. `LogValue.error` becomes a structured object: Swift type, description, and for `NSError`-bridged
   errors domain, code and the `NSUnderlyingErrorKey` chain, recursively. Every existing call site
   gains it without change. Unit test for the shape.
2. Fix the two discarded errors (10, 11): log at `.error` with the error, keep behaviour.
3. Lifecycle (1, 2) and refresh triggers (3): a `RefreshTrigger` passed to `ScheduleStore.refresh`
   by every caller, logged with whether it joined an in-flight refresh.
4. User actions (4–9): a new `AppLog.ui` channel with one fixed label per action kind
   (`weekend shown`, `sheet opened`, `sheet closed`, `setting changed`, `link opened`,
   `card dismissed`) and fields naming which one. Settings log the key and new value, never more.
5. Document the audit-log contract and collection commands in `docs/guides/` (troubleshooting:
   `log collect --device`, `log show --style ndjson` predicates per category).

## Decisions

- Labels are shared across platforms: the Mac's popover About/Settings screens log as
  `sheet opened` / `sheet closed`, through `AppLog.sheet`, the one implementation.
- `weekend shown` is logged where a person moved, with `via`; placing the pager at launch is not
  a user action and is not logged as one.
- Where the system cannot report whether an open worked (`Link`, `OpenURLAction`), the label is
  `link chosen`; a reported failure is an `…open failed` error.
- `scripts/collect_logs.py` owns the `AppLog` line parser and subsystem name; `alerts_check.py` and
  `mac_screenshots.py` import them instead of their own copies.

## Acceptance

- [x] Every inventory row is logged at `.notice` (or `.error` for failures): rows 1–2 `lifecycle`
  in `NoSpoilersApp` and `NoSpoilersMacApp`; 3 `ScheduleStore.refreshTask` with every caller passing
  a `RefreshTrigger`; 4–9 and 13, 15–16 `ui` at their sites; 10–11 `ScheduleStore`, Mac
  `ContentView`; 12 `LogValue.error`; 14 `SessionAlertScheduler`.
- [x] No `try?` discards an error in app code (`grep -rn "try?"` over both app targets and Core
  sources: none outside comments).
- [x] `LogValue.error` keeps type, detail, debug description, decoding path and cause chain:
  `LogChannelTests` Swift, Foundation and decoding error cases.
- [x] `docs/guides/troubleshooting.md` documents collection from iPhone, Mac, simulator and archive
  with `scripts/collect_logs.py`, run for real against mac, simulator and archive, and the iphone
  path as dry run and non-root refusal.
- [x] `scripts/verify-core-tests.sh` 200 tests, 0 failures; `verify-python-selftests.sh` 7/7;
  iOS, macOS and widget builds succeed. On the `NoSpoilers-iPhone` simulator, collected with
  `collect_logs.py --source simulator`: scene phases, refresh triggers with `joined`, bounded
  `session-end` summaries, and the structured background-refresh refusal.
- [x] Independent review: 13 findings, then 4 from the fixes, all resolved. Spoiler-safety review:
  no breach; the raw OpenF1 link in the guide was removed.
