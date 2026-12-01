# Browse past and future weekends in the macOS popover

The iPhone app pages through every weekend of the season; the macOS popover shows only the one it
picks as current, so there is no way to look ahead to a later round or back at an earlier one.

## Approach

- **One rule for "the current weekend".** iOS `ContentView.initialWeekendIndex` (live weekend,
  else one finished in the last 24h, else the next with an upcoming session, else the last) and the
  macOS `WeekendPopoverView.body` `displayWeekend` closure (recently finished within 24h, else
  `RaceWeekendResolver.firstActiveWeekend`) are two implementations of the same decision. Move the
  iOS rule into `RaceWeekendResolver` as the single owner, with unit tests, and use it on both.
  Visible macOS change: out of season the popover opens on the last round instead of the
  "Off season" card, so there is something to browse from; the card stays for an empty schedule.
- **Neighbours from Core.** `RaceWeekendResolver.nextWeekend(after:in:)` exists; add the matching
  `previousWeekend(before:in:)`.
- **macOS UI.** The popover keeps the weekend the user moved to while open and reopens on the
  current one. Header chrome row like iOS: wordmark left; on the right a "Current" button (shown
  only when away from the current weekend) and previous/next chevron buttons with tooltips,
  accessibility labels and arrow-key shortcuts, disabled at either end. The weekend name and
  flag move to their own centred row.
- **Arrow keys need a click first.** The popover opens without activating the app
  (`togglePopover`), so its window is not key until clicked. Activating on open would take focus
  from the user's frontmost app and change dismissal; not done.
- **"Next up" follows iOS.** `RaceWeekendResolver.nextUpWeekend` shows the next round only while
  the shown weekend has a session to run, on both apps — otherwise a past round browsed to would
  count down to a date already gone. On macOS this also hides it after the current weekend ends.
- **Empty schedule.** The macOS card now says "Schedule unavailable" like iOS and the widget; the
  "Off season" strings are deleted, since off season now shows the last round.
- **Strings.** iOS's `Strings.Navigation` labels move to Core since both apps now use them; the
  previous/next labels are added there.

## Result

Landed in `f6f7eb7`. `scripts/verify-core-tests.sh` 182 pass (homeWeekend, nextUpWeekend and
previous/next tests added); `scripts/verify-mac-build.sh` and `scripts/verify-ios-build.sh`
succeed. Independent UI review: all findings resolved. The running popover has not been
looked at.

## Acceptance

- Previous/next step one round at a time through the whole season and stop at both ends.
- "Current" appears only away from the current weekend and returns to it; reopening the popover
  shows the current weekend.
- iOS opens on the same weekend as before (shared rule, unit-tested).
- `scripts/verify-core-tests.sh`, `scripts/verify-mac-build.sh`, `scripts/verify-ios-build.sh` pass.
