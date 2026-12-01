# Troubleshooting

Every process — the iOS app, the macOS menu-bar app, the widget extension, App Intents — writes
its audit log through `AppLog` (`NoSpoilersCore/Sources/NoSpoilersCore/AppLog.swift`): subsystem
`pomocorp.NoSpoilers`, one JSON object per line with a fixed `msg` label. `.notice` and `.error`
lines persist in the device's unified log store for a few days; `.debug` lines are never stored.
Lines carry schedule identity and timing only.

## Collect

`scripts/collect_logs.py` reads the store and writes
`tmp/logs/collect-<UTC time>-<source>/app.ndjson`: one record per app line, ordered, with the
executable, category and level beside the line's own fields. It prints only the path of its own
audit log (`collect.log`), which records each command, its duration and exit status.

| Source | Command | Needs |
|--------|---------|-------|
| This Mac (menu-bar app, its widget) | `scripts/collect_logs.py --source mac --last 2d` | nothing |
| A simulator | `scripts/collect_logs.py --source simulator --device NoSpoilers-iPhone --last 1h` | the simulator booted |
| An iPhone | `sudo scripts/collect_logs.py --source iphone --last 3d` (add `--device "<name>"` when several are connected) | connected over USB, unlocked and trusted; root, because `log collect --device` requires it |
| An archive someone sent | `scripts/collect_logs.py --source archive --archive <path>.logarchive` | the archive |

A tester without a Mac can send a sysdiagnose instead; its `system_logs.logarchive` is an
archive source. `--dry-run` records the commands without running them. `--help` lists options.

## Read

```
jq -c '{t, executable, category, msg}' tmp/logs/collect-…/app.ndjson     # the run, one line each
jq -c 'select(.level == "Error")' tmp/logs/collect-…/app.ndjson       # every failure
jq -c 'select(.category == "launch")' tmp/logs/collect-…/app.ndjson   # which build, each process start
```

| Category | What it answers |
|----------|-----------------|
| `launch` | Which build and process wrote what follows. Read first. |
| `lifecycle` | Whether anyone was using the app: iOS `scene phase`; macOS `popover shown` / `popover closed`, `system sleeping` / `system woke`, `terminating`. A gap after a `launched` with no `terminating` is a kill or a crash, not a quit. |
| `store` | Each refresh: its `trigger` (launch, appeared, pull, foreground, timer, popover, background), whether it `joined` one in flight, its outcome, widget reloads asked for. |
| `schedule` | The schedule feed fetch. |
| `cache` | App Group cache reads and writes, and the confirmed-finish count a widget saw. |
| `session-end` | Every finish-confirmation pass: `end confirmed` per session, then `finish lookup complete` with what is still `notListed` / `notPublished`, or `refused` (OpenF1 401 while a session is live), `cancelled`, `failed`. `watch armed` / `watch idle` say when it looks next. |
| `background` | iOS background app refresh: requested, woken, complete, refused. |
| `widget` | Timelines built and their reload dates; widget install checks. |
| `alerts`, `activity`, `intents` | Notifications (including `presented in foreground` and `alert opened` when one is tapped), Live Activities, Siri and Shortcuts. |
| `ui` | What the person did: `weekend shown` (with `via`: swipe, page dots, current weekend, previous, next), `sheet opened` / `sheet closed` (about, help, settings, launch problem — the Mac's popover screens use the same labels), `setting changed` (key and value; launch at login also its resulting `status`), `link chosen`, `system settings chosen` (each with an `…open failed` error when the system says it could not), `card dismissed`, `quit chosen`. |

An `error` field is an object: `type`, `detail`, `domain`, `code`, `debug` when the error carries
one, the `url` for a network error, and the wrapped `cause`. A decoding error's `detail` names the
field that broke. Lists of session ids are `{count, first}`, the first ten.

## Known patterns

**A session stays "Finish not confirmed".** Only a confirmed finish from OpenF1 makes a session
Finished, and only the app (not the widget) looks one up. In `session-end`:

- No passes at all around the time: the app was not run (`lifecycle`, `launch`) and background
  refresh did not run (`background`). Qatar 2026 on a second test phone: no app process from
  Saturday to Tuesday, and its widget read `confirmedEnds: 0`.
- `finish lookup complete` with the session in `notListed`: OpenF1 has no session of that name
  within two days of the scheduled start.
- In `notPublished`: OpenF1 has not published its `SESSION FINISHED` yet. A later pass's
  `end confirmed` line, with its `endedAt`, shows when it arrived. Do not open OpenF1's
  `race_control` responses to check: their records carry fields the app never decodes, such as
  lap numbers, which can reveal how a race went.
- `finish lookup refused`: another session is live and OpenF1's free tier refuses every query;
  it clears when that session ends.

**The widget shows something stale.** In `widget`, compare `timeline built` `now` and `reloadAt`
with when the change happened, and in `store` whether a `widget reload requested` followed it.
