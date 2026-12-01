#!/usr/bin/env python3
"""Collect No Spoilers' audit log from a Mac, a simulator, an iPhone or a saved log archive.

Every line the apps and the widget write goes through `AppLog` (subsystem
`pomocorp.NoSpoilers`) as one JSON object, and `.notice`/`.error` lines are kept
in the unified log store. This reads them back and writes one file of app records
a person or `jq` can read in order:

    {"t": "...", "executable": "NoSpoilersApp", "category": "session-end",
     "level": "Default", "msg": "end confirmed", ...the line's own fields}

Sources:

  mac        this Mac's log store (the menu-bar app and its widget)
  simulator  a booted simulator, `--device` (default NoSpoilers-iPhone)
  iphone     a connected, trusted iPhone through `log collect --device`, which
             needs root: run `sudo scripts/collect_logs.py --source iphone`
  archive    a `.logarchive` someone already collected, `--archive PATH`

Output goes to tmp/logs/collect-<UTC time>-<source>/: `app.ndjson` (the app
records), `raw.ndjson` (everything `log show` returned for the subsystem), the
`.logarchive` for an iPhone, and `collect.log`, this run's own audit log. Only the
path of `collect.log` is printed; read the rest from the files.

Examples:

  scripts/collect_logs.py --source mac --last 2d
  scripts/collect_logs.py --source simulator --last 30m
  sudo scripts/collect_logs.py --source iphone --last 3d
  scripts/collect_logs.py --source archive --archive tmp/logs/qatar-race/iphone.logarchive
  jq -c 'select(.category == "session-end")' tmp/logs/collect-.../app.ndjson

Exit status: 0 collected, 1 a stage failed (see collect.log), 2 invalid usage.

`event_fields` and `SUBSYSTEM` are the one parser of an `AppLog` line and the one
spelling of its subsystem; `alerts_check.py` and `mac_screenshots.py` import them.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
import tempfile
import traceback
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SUBSYSTEM = "pomocorp.NoSpoilers"
PREDICATE = f'subsystem BEGINSWITH "{SUBSYSTEM}"'
SOURCES = ("mac", "simulator", "iphone", "archive")
LOG = "/usr/bin/log"  # explicit: zsh has a builtin of the same name
DEFAULT_LAST = "3d"
DEFAULT_DEVICE = "NoSpoilers-iPhone"
# `log collect` over USB for a few days of a phone's store has taken a few minutes;
# `log show` over an archive or the local store well under one.
COLLECT_TIMEOUT_S = 900
SHOW_TIMEOUT_S = 600
LAST_PATTERN = re.compile(r"^[0-9]+[smhd]$")


class Audit:
    """One JSON object per line, the same shape as the app's own `LogChannel` lines."""

    def __init__(self, path: Path) -> None:
        self.path = path

    def write(self, level: str, msg: str, **fields: object) -> None:
        record = {"t": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
                  "level": level, "msg": msg, **fields}
        with self.path.open("a", encoding="utf-8") as handle:
            handle.write(json.dumps(record, default=str) + "\n")


def show_command(source: str, last: str, device: str, archive: Path | None) -> list[str]:
    """The `log show` that reads the app's records for a source."""
    show = [LOG, "show", "--style", "ndjson", "--info", "--predicate", PREDICATE]
    if source == "mac":
        return show + ["--last", last]
    if source == "simulator":
        # `simctl spawn` resolves the program inside the simulator's own root, which has `log`
        # on its path but no `/usr/bin/log`.
        return ["xcrun", "simctl", "spawn", device, "log"] + show[1:] + ["--last", last]
    if archive is None:
        raise ValueError(f"{source} needs an archive path")
    # `log show` on an archive takes the archive as its first operand; the store's own
    # window already bounds it, and `--last` is relative to now, not to the archive.
    return [LOG, "show", str(archive), "--style", "ndjson", "--info", "--predicate", PREDICATE]


def collect_command(last: str, device: str | None, output: Path) -> list[str]:
    """The `log collect` that copies a connected iPhone's store into `output`."""
    # `--device` is "the first device found"; `--device-name` replaces it, never joins it.
    target = ["--device-name", device] if device else ["--device"]
    return [LOG, "collect", *target, "--last", last, "--output", str(output)]


def _entry_and_fields(raw_line: str) -> tuple[dict, dict] | None:
    try:
        entry = json.loads(raw_line)
    except json.JSONDecodeError:
        return None
    if not isinstance(entry, dict) or not str(entry.get("subsystem", "")).startswith(SUBSYSTEM):
        return None
    try:
        fields = json.loads(entry.get("eventMessage", ""))
    except (json.JSONDecodeError, TypeError):
        return None
    if not isinstance(fields, dict):
        return None
    return entry, fields


def event_fields(raw_line: str) -> dict | None:
    """The `AppLog` line inside one `log show`/`log stream` ndjson line, or None.

    Those commands also emit a non-JSON banner and records whose message is not ours
    (other subsystems under the same process); both are skipped, never guessed at.
    """
    parsed = _entry_and_fields(raw_line)
    return parsed[1] if parsed else None


def app_record(raw_line: str) -> dict | None:
    """One ndjson line as an app record: its time, process, category and level, then its fields."""
    parsed = _entry_and_fields(raw_line)
    if parsed is None:
        return None
    entry, fields = parsed
    return {"t": entry.get("timestamp"),
            # Not `process`: `AppLog.launched` writes a field of that name ("ios", "widget").
            "executable": Path(str(entry.get("processImagePath", ""))).name,
            "category": entry.get("category"),
            "level": entry.get("messageType"),
            **fields}


def run_stage(audit: Audit, stage: str, command: list[str], timeout: int,
              stdout_path: Path | None = None) -> bool:
    started = dt.datetime.now(dt.timezone.utc)
    audit.write("info", "stage started", stage=stage, command=command, timeoutSeconds=timeout)
    stdout = stdout_path.open("w", encoding="utf-8") if stdout_path else subprocess.PIPE
    try:
        result = subprocess.run(command, stdout=stdout, stderr=subprocess.PIPE, text=True, timeout=timeout)
    except subprocess.TimeoutExpired as error:
        audit.write("error", "stage timed out", stage=stage, timeoutSeconds=timeout,
                    stderr=(error.stderr or "")[-4000:] if isinstance(error.stderr, str) else None)
        return False
    except OSError as error:
        audit.write("error", "stage could not start", stage=stage, error=repr(error))
        return False
    finally:
        if stdout_path:
            stdout.close()
    seconds = round((dt.datetime.now(dt.timezone.utc) - started).total_seconds(), 1)
    outcome = {"stage": stage, "exitStatus": result.returncode, "seconds": seconds,
               "stderr": result.stderr[-4000:]}
    if result.returncode < 0:
        audit.write("error", "stage killed by signal", signal=-result.returncode, **outcome)
        return False
    if result.returncode != 0:
        audit.write("error", "stage failed", **outcome)
        return False
    audit.write("info", "stage finished", **outcome)
    return True


def extract(audit: Audit, raw: Path, out: Path) -> int:
    count = 0
    with raw.open(encoding="utf-8") as source, out.open("w", encoding="utf-8") as target:
        for line in source:
            record = app_record(line)
            if record is not None:
                target.write(json.dumps(record) + "\n")
                count += 1
    audit.write("info", "app records written", path=str(out), records=count)
    return count


def parse(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--source", choices=SOURCES, help="where to read from (required)")
    parser.add_argument("--last", help=f"how far back, as N followed by s, m, h or d (default {DEFAULT_LAST}); "
                                         "not for --source archive, which holds what it holds")
    parser.add_argument("--device", help=f"simulator name (default {DEFAULT_DEVICE}) or iPhone name "
                                         "(default: the one connected device)")
    parser.add_argument("--archive", type=Path, help="a .logarchive, for --source archive")
    parser.add_argument("--dry-run", action="store_true", help="write the commands to the audit log and run none")
    parser.add_argument("--selftest", action="store_true", help="run this script's own checks and exit")
    args = parser.parse_args(argv)
    if args.selftest:
        return args
    problems = []
    if args.source is None:
        problems.append("--source is required")
    if args.last is not None and not LAST_PATTERN.match(args.last):
        problems.append(f"--last {args.last!r} is not N followed by s, m, h or d")
    if args.source == "archive" and args.last is not None:
        problems.append("--last does not apply to --source archive")
    if args.source == "archive" and (args.archive is None or not args.archive.is_dir()):
        problems.append("--source archive needs --archive pointing at an existing .logarchive")
    if args.source != "archive" and args.archive is not None:
        problems.append("--archive is only for --source archive")
    if problems:
        parser.print_usage(sys.stderr)
        for problem in problems:
            print(f"error: {problem}", file=sys.stderr)
        sys.exit(2)
    if args.last is None:
        args.last = DEFAULT_LAST
    return args


def give_back_to_repo_owner(paths: list[Path]) -> None:
    """Under `sudo`, hand what this run created back to whoever owns the checkout.

    Otherwise `tmp/logs` and the collection are root's, and the next script run as the
    person cannot write there. The owner is read from the checkout, not the environment.
    """
    if os.getuid() != 0:
        return
    owner = REPO.stat()
    for path in paths:
        for root, dirs, files in os.walk(path):
            for name in [root, *(os.path.join(root, d) for d in dirs), *(os.path.join(root, f) for f in files)]:
                os.lchown(name, owner.st_uid, owner.st_gid)


def main(argv: list[str]) -> int:
    args = parse(argv)
    if args.selftest:
        return selftest()
    logs = REPO / "tmp" / "logs"
    # The highest directory this run creates, so a run under `sudo` gives all of it back.
    created = next((path for path in (REPO / "tmp", logs) if not path.exists()), None)
    logs.mkdir(parents=True, exist_ok=True)
    stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    # Unique even for two runs in the same second.
    out_dir = Path(tempfile.mkdtemp(prefix=f"collect-{stamp}-{args.source}-", dir=logs))
    audit = Audit(out_dir / "collect.log")
    print(audit.path)
    try:
        return collect(args, out_dir, audit)
    except Exception as error:  # recorded with its stack, then reported by exit status
        audit.write("error", "collection crashed", error=repr(error), stack=traceback.format_exc())
        return 1
    finally:
        give_back_to_repo_owner([created] if created else [out_dir])


def collect(args: argparse.Namespace, out_dir: Path, audit: Audit) -> int:
    audit.write("info", "collection started", source=args.source, last=args.last,
                device=args.device, archive=str(args.archive) if args.archive else None,
                dryRun=args.dry_run, uid=os.getuid())

    archive = args.archive
    stages: list[tuple[str, list[str], int, Path | None]] = []
    if args.source == "iphone":
        archive = out_dir / "iphone.logarchive"
        stages.append(("collect", collect_command(args.last, args.device, archive), COLLECT_TIMEOUT_S, None))
    device = args.device or DEFAULT_DEVICE
    raw = out_dir / "raw.ndjson"
    stages.append(("show", show_command(args.source, args.last, device, archive), SHOW_TIMEOUT_S, raw))

    if args.dry_run:
        for stage, command, timeout, _ in stages:
            audit.write("info", "stage skipped for dry run", stage=stage, command=command, timeoutSeconds=timeout)
        audit.write("info", "collection finished", status="dry run")
        return 0

    if args.source == "iphone" and os.getuid() != 0:
        audit.write("error", "collection refused", reason="log collect --device needs root",
                    rerun="sudo scripts/collect_logs.py --source iphone")
        return 1

    for stage, command, timeout, stdout_path in stages:
        if not run_stage(audit, stage, command, timeout, stdout_path):
            audit.write("error", "collection failed", stage=stage)
            return 1
    records = extract(audit, raw, out_dir / "app.ndjson")
    audit.write("info", "collection finished", status="ok", records=records, directory=str(out_dir))
    return 0


def selftest() -> int:
    failures = []

    def check(name: str, condition: bool) -> None:
        if not condition:
            failures.append(name)

    ours = json.dumps({"subsystem": SUBSYSTEM, "category": "session-end", "messageType": "Default",
                       "timestamp": "2026-12-01 10:30:11.000000+0000",
                       "processImagePath": "/private/var/containers/NoSpoilersApp.app/NoSpoilersApp",
                       "eventMessage": json.dumps({"msg": "end confirmed", "key": 11428})})
    record = app_record(ours)
    check("an app line becomes a record carrying its own fields",
          record is not None and record["msg"] == "end confirmed" and record["key"] == 11428
          and record["category"] == "session-end" and record["executable"] == "NoSpoilersApp")
    check("another subsystem is skipped",
          app_record(json.dumps({"subsystem": "com.apple.chrono", "eventMessage": "{}"})) is None)
    check("a non-JSON message is skipped",
          app_record(json.dumps({"subsystem": SUBSYSTEM, "eventMessage": "Unknown key"})) is None)
    check("the log show banner is skipped", app_record("Filtering the log data using ...") is None)

    check("mac reads the local store", show_command("mac", "2d", DEFAULT_DEVICE, None)[:2] == [LOG, "show"])
    check("simulator reads through simctl",
          show_command("simulator", "1h", "NoSpoilers-iPad", None)[:6]
          == ["xcrun", "simctl", "spawn", "NoSpoilers-iPad", "log", "show"])
    check("an archive is the operand and no --last is passed",
          show_command("archive", "3d", DEFAULT_DEVICE, Path("x.logarchive"))[2] == "x.logarchive"
          and "--last" not in show_command("archive", "3d", DEFAULT_DEVICE, Path("x.logarchive")))
    check("collect takes the first device unless one is named",
          collect_command("3d", None, Path("o"))[2] == "--device"
          and "--device-name" not in collect_command("3d", None, Path("o")))
    check("a named device replaces --device rather than joining it",
          collect_command("3d", "Phone", Path("o"))[2:4] == ["--device-name", "Phone"]
          and "--device" not in collect_command("3d", "Phone", Path("o")))
    check("event_fields returns the line's own fields", event_fields(ours) == {"msg": "end confirmed", "key": 11428})
    check("--last accepts N[smhd]", bool(LAST_PATTERN.match("30m")) and not LAST_PATTERN.match("3 days"))

    with tempfile.TemporaryDirectory(dir=REPO / "tmp") as scratch:
        raw = Path(scratch) / "raw.ndjson"
        raw.write_text("banner\n" + ours + "\n", encoding="utf-8")
        audit = Audit(Path(scratch) / "collect.log")
        check("extract writes only app records", extract(audit, raw, Path(scratch) / "app.ndjson") == 1)

    for failure in failures:
        print(f"FAIL {failure}")
    print(f"collect_logs selftest: {len(failures)} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
