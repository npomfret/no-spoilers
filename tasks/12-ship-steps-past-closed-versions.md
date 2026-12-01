# Ship steps past a released version instead of refusing

## Problem

`Ship iOS` #5/#6 and `Ship macOS` #5/#6 (2026-12-01, commit `9551d82`) built nothing:
`ios 1.1.7 is closed to new builds: it is READY_FOR_SALE`. Apple released 1.1.7 after the
24 Nov uploads (`build/10068`, `build/10069`), and `submit_build.py` refuses a closed train
and hands a person two manual commands (`tag_approved.py`, `open-version.sh`). Until someone
runs them, nothing that landed since 24 Nov can reach testers. The user's requirement: Ship
must work when pressed; new code ships under a new number.

## Decision

Every Ship already gets a new build number (`build/N`). The marketing version only has to
move once Apple has released the one the project holds; moving it on every Ship would reset
external TestFlight review each time.

`submit_build.py` chooses the version it ships: the committed `MARKETING_VERSION` while
Apple still takes builds of it, otherwise the next patch version past every one App Store
Connect reports released on that platform (`appstore_status.closed_train`, asked per step).
It is stamped with `MARKETING_VERSION=X.Y.Z` on the `xcodebuild archive` command line,
exactly as the build number already is, so nothing is committed and the archived commit is
still the verified one. The `build/N` tag message already records `platform vX.Y.Z`.

This reverses the 2026-09-10 rule "nothing that archives picks a version". That rule's
reason was that a version *committed* by the archiver produced an unverified commit; a
command-line stamp does not. Its cost: the committed `MARKETING_VERSION` becomes the floor,
not necessarily what last shipped. `open-version.sh` stays for deliberate jumps (1.2.0).
`tag_approved.py` stays its own tool; Ship now runs it for versions it steps past (below).

## Review fixes

- `appstore_status.closed_train` closed only versions on the store. Apple closes a train at
  approval (`ITMS-90062` after 1.1.3's approval), so `CLOSED` adds `PENDING_DEVELOPER_RELEASE`,
  `PENDING_APPLE_RELEASE` and `PROCESSING_FOR_APP_STORE`; `approved_build` keeps `SHIPPED`.
- The removed refusal was the only prompt for `tag_approved.py`. `submit_build.py:
  approval_commands` now runs it (`--apply` only on a delivering run) for each stepped-past
  version on the store, before reserving; a failure stops the run.

## Acceptance

- [x] `submit_build.py` ships the committed version when open, the next open patch when it
  is closed, and stops after `VERSION_STEPS` closed steps naming `open-version.sh`.
- [x] `MARKETING_VERSION` reaches `xcodebuild archive`; `bundle_problems` checks the chosen
  version in every bundle (unchanged check, now fed the chosen version).
- [x] Selftests cover the choice, the command, closed-at-approval and approval tagging, and
  fail when each is broken; `scripts/verify-python-selftests.sh` exit 0 (submit_build 64,
  appstore_status 129).
- [x] Read-only against App Store Connect: both platforms choose 1.1.8 past 1.1.7
  READY_FOR_SALE; `tag_approved.py ios|macos 1.1.7` would tag 9e78f61 (`build/10068`,
  `build/10069`).
- [x] Docs, script comments and the release skill describe the new rule.
- [ ] Not run: a real archive. The first `Ship` press after landing proves the stamp reaches
  the app and widget (`bundle_problems` stops it before upload otherwise).
