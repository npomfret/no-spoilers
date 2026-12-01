#!/usr/bin/env python3
"""What App Store Connect currently holds for this app, and what needs a person.

One app record covers both platforms — macOS and iOS share
`pomocorp.NoSpoilers.NoSpoilersMac` under Universal Purchase — so the two live
almost separate lives in App Store Connect: separate versions, separate listing
text, separate screenshots, separate review submissions, and one shared set of
app-level answers. Nothing in the UI shows them side by side, and the state that
matters most is the easiest to miss: **on 2026-08-09 the macOS 1.0.21 was
READY_FOR_SALE while the iOS 1.0.21 of the same version number had been
REJECTED for three months.** This prints both.

It also reports TestFlight, where the thing worth knowing is not what exists but
**which build the testers can actually install**. Handing a build over is a
command somebody runs — see docs/guides/building.md — so the newest build
reaching nobody is the ordinary state after every push, and
warning about it would leave this permanently red. Being *behind* is reported
and never chased; only being able to install nothing at all is a problem.

**Both platforms, because a release ships both.** The tester groups are app-wide
and printed once; the walk that finds the installable build is per platform and
runs twice.

It issues `GET`s and nothing else. `scripts/submit_build.py` is the only thing
here that uploads, nothing here submits for review, and
`scripts/testflight_distribute.py` is the only one that hands a build to a group — it shares the build-selection
helpers below so the two cannot disagree about which build is newest.

**Two required pages cannot be read at all, and are printed as unknown rather
than left out.** App Privacy — the data-collection questionnaire — has no App
Store Connect API endpoint anywhere; fastlane authenticates with an Apple ID web
session for that one action precisely because none exists. Price and
availability are in the API and refused to a Developer-level key. A checklist
that silently omits a required item reads as a finished checklist.

**Rejection reasons are not in this API either.** Three states are readable and
no prose is: a version reads `REJECTED`, its submission reads
`UNRESOLVED_ISSUES`, and each item inside that submission reads `REJECTED` or
`APPROVED` — which says *what* was refused when a submission holds more than the
version alone. Why is another matter. Resolution Center has no endpoint at all,
not a forbidden one: `/v1/resolutionCenterThreads` and
`/v1/resolutionCenterMessages` both answer `PATH_ERROR ... does not exist`, as
does the relationship spelling off the app. What App Review said is in the
browser.

The exit code is the answer to "is anything waiting on me": 0 when nothing this
report can see needs a person, 1 when something does.

Stdlib only. The ES256 token is built from `openssl` and twenty lines of ASN.1
rather than a Ruby or Python dependency tree, so this runs on a clean machine
with nothing installed. Every other script here imports its key, issuer and
app from this one.

Usage:
    scripts/appstore_status.py
    scripts/appstore_status.py --json
    scripts/appstore_status.py --spent ios 1.1.3 10023
    scripts/appstore_status.py --train ios 1.1.3
    scripts/appstore_status.py --next-build
    scripts/appstore_status.py --approved ios 1.1.2
    scripts/appstore_status.py --selftest
"""

from __future__ import annotations

import argparse
import base64
import json
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
from collections.abc import Callable
from pathlib import Path
from apple_ship_version import CLOSED_STATES

API = "https://api.appstoreconnect.apple.com"

# The app, the Developer key every read uses, and the team's issuer. Constants
# rather than flags because a report that silently described a different app
# would be worse than one that fails.
BUNDLE_ID = "pomocorp.NoSpoilers.NoSpoilersMac"
KEY_ID = "S394C74APG"
ISSUER_ID = "69a6de6e-6d3e-47e3-e053-5b8c7c11a4d1"


def key_path(key_id: str) -> Path:
    """Where a downloaded App Store Connect key lives.

    A function rather than one constant because this is not the only key:
    `scripts/testflight_distribute.py` needs an App Manager key, and this one is
    Developer level. Same directory, same naming — Apple's own.
    """
    return Path.home() / ".appstoreconnect" / "private_keys" / f"AuthKey_{key_id}.p8"


KEY_PATH = key_path(KEY_ID)


def require_key(key: Path, absent: str) -> Path:
    """The key, or a refusal that says which of the two problems this is.

    `Path.exists()` answers False for a key that is there but cannot be
    reached — it swallows the `OSError` — so both callers reported a
    locked-down `~/.appstoreconnect/private_keys` as "no private key at ...".
    That message asks for a key that is already on disk, and the download it
    sends you for does nothing about the permission that denied the stat
    (2026-09-09, an agent sandbox denying reads under the key directory).

    Nothing here reads the key. `stat` is metadata; openssl still does the only
    read there is.
    """
    try:
        key.stat()
    except FileNotFoundError:
        raise SystemExit(f"no private key at {key}\n{absent}") from None
    except OSError as denial:
        raise SystemExit(
            f"cannot reach the private key at {key}: {denial.strerror}\n"
            "The key is not the problem — something is refusing access to it. Check the "
            "permissions on the file and on the directory holding it, and whether this "
            "process is confined to a sandbox that excludes them."
        ) from None
    return key

# App Store Connect rejects a token older than twenty minutes. A run is well
# inside that; this is not a session.
TOKEN_LIFETIME = 1200
TIMEOUT = 30

# Asking for the next build number again when App Store Connect does not answer:
# three tries, five then ten seconds apart, and no read begins past the deadline.
# TIMEOUT bounds one socket operation, not one read, so the worst case allows a
# read begun at the deadline three of them: connect, response and body.
# `submit_build.py`'s selftest holds NEXT_BUILD_WORST under the limit it puts on
# the whole of `next_build_number`.
NEXT_BUILD_ATTEMPTS = 3
NEXT_BUILD_PAUSE = 5.0
NEXT_BUILD_DEADLINE = 180.0
NEXT_BUILD_WORST = NEXT_BUILD_DEADLINE + 3 * TIMEOUT

# Screenshot display types are one Apple enum covering every device Apple has
# shipped, and the smaller sizes are derived from the largest in each family, so
# what matters is whether a family has any images at all. Grouped by platform
# because an iPad set on a macOS version means nothing.
FAMILIES = {
    "IOS": (("iPhone", "APP_IPHONE"), ("iPad", "APP_IPAD")),
    "MAC_OS": (("desktop", "APP_DESKTOP"),),
}

# What each App Store state means for the only question worth asking: is
# somebody expected to do something. Apple's vocabulary mixes "you are editing
# this", "Apple is looking at it" and "it is out" into one field.
WORKING = {
    "PREPARE_FOR_SUBMISSION": "being written",
    "DEVELOPER_REJECTED": "you pulled it back",
    "REJECTED": "App Review said no",
    "METADATA_REJECTED": "App Review objected to the listing, not the binary",
    "INVALID_BINARY": "the build was refused",
    "PENDING_DEVELOPER_RELEASE": "approved, waiting for you to release it",
}
WAITING = {
    "WAITING_FOR_REVIEW": "queued at Apple",
    "IN_REVIEW": "Apple is looking at it",
    "PENDING_APPLE_RELEASE": "approved, Apple releases it",
    "PROCESSING_FOR_APP_STORE": "publishing",
}

# States only a version that reached the store can be in. Used for one
# question — has this *platform* ever shipped — which is not the same question
# as whether the app has. See `first` below.
SHIPPED = {"READY_FOR_SALE", "READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION", "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE"}

# States in which a version takes no more builds: on the store, and also approved but not yet
# released. Apple closes a train at approval, not at release: once 1.1.3 was approved on
# 2026-09-07 every further upload of it was refused (`ITMS-90186`, `ITMS-90062`, which asks for a
# version above "the previously approved version").
CLOSED = CLOSED_STATES

# The listing fields App Store Connect will not accept a submission without,
# under the names this report prints. Everything else is reported and never
# chased: a marketing URL is a decision, not an omission.
REQUIRED_TEXT = (
    ("description", "description"),
    ("keywords", "keywords"),
    ("supportUrl", "support URL"),
)

CONTACT = (
    ("contactFirstName", "first name"),
    ("contactLastName", "last name"),
    ("contactEmail", "email"),
    ("contactPhone", "phone"),
)

# Read from App Review details, and deliberately not all of them: the response
# carries `demoAccountPassword` in the clear, and a status report — especially
# one with a `--json` mode whose output ends up pasted somewhere — has no reason
# to hold a password at all. Whether one is set is the only part worth knowing.
REVIEW_FIELDS = tuple(key for key, _ in CONTACT) + ("demoAccountName", "demoAccountRequired", "notes")

# The platforms this report's TestFlight section covers, in the order it prints
# them.
#
# It was `IOS` alone until 2026-08-17, written when the Mac app had no
# TestFlight story at all. Xcode Cloud began archiving macOS on 2026-08-14, so
# from that day **every push uploaded a Mac build this section could not see** —
# and a stranded Mac build printed identically to no Mac build, which is the one
# failure the section exists to catch. Measured on macOS 1.1.1 build 15:
# `processingState VALID`, `include=betaGroups` empty, report silent.
#
# Every platform `testflight_distribute.py` can deliver to has to appear here,
# because the report is what tells you whether a delivery landed: a platform it
# cannot see is one where "nothing was handed over" and "everything is fine" are
# the same output. That is guaranteed rather than checked — the command builds
# its `--platform` choices from this same dict, so the two cannot drift the way
# two constants in two files could.
#
# These are the `filter[preReleaseVersion.platform]` values that `/v1/builds`
# wants. Apple spelled the same platform `MACOS` in the Xcode Cloud action's
# `CiPlatform`, which is gone from this repo with the rest of that path; the
# two spellings are why anything here says which call a value belongs to.
PLATFORM_FLAGS = {"ios": "IOS", "macos": "MAC_OS"}
TESTFLIGHT_PLATFORMS = tuple(PLATFORM_FLAGS.values())


def platform_flag(platform: str) -> str:
    """The `--platform` value that hands a build over on this platform.

    Absence is a programming error rather than a state to report: every platform
    the report covers is one the command can deliver to, which is the property
    the shared dict above exists to hold.
    """
    flag = next((f for f, value in PLATFORM_FLAGS.items() if value == platform), None)
    if flag is None:
        raise SystemExit(f"no --platform flag delivers to {platform}")
    return flag

# How far back to walk looking for a build some tester group holds. Handing a
# build over is a command somebody runs rather than a post-action —
# docs/guides/building.md — so the newest builds sit
# in no group as a matter of course, and this walk is the ordinary path rather
# than a fallback.
#
# It was ten, on the reasoning that anything further back means nothing has been
# delivered in a long time. Measured on 2026-08-17, the day macOS joined this
# section: **the macOS answer sat at position eleven.** Mac testers were on
# build 10001 and the walk stopped one short of finding it, so the platform
# reported as delivering nothing when it was merely behind. Twenty covers every
# live Mac build there is today with room to spare, and the walk stops at the
# first hit, so the cost is only paid when the answer really is a long way back.
DISTRIBUTION_WALK = 20


def _b64(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def der_to_raw(der: bytes) -> bytes:
    """An ECDSA DER signature as the 64-byte `r || s` that JOSE requires.

    `openssl dgst -sign` emits `SEQUENCE { INTEGER r, INTEGER s }`; ES256 wants
    the two values bare, each left-padded to 32 bytes. DER stores them signed,
    so a value whose top bit is set carries a leading zero that must come off
    and a short value needs padding back on — get either wrong and the signature
    verifies locally and Apple returns 401.
    """
    if not der or der[0] != 0x30:
        raise ValueError("not a DER SEQUENCE")
    index = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    out = b""
    for _ in range(2):
        if der[index] != 0x02:
            raise ValueError("expected a DER INTEGER")
        length = der[index + 1]
        value = der[index + 2 : index + 2 + length].lstrip(b"\x00")
        if len(value) > 32:
            raise ValueError("integer wider than P-256")
        out += value.rjust(32, b"\x00")
        index += 2 + length
    return out


def token(issuer: str, key_id: str, key_file: Path, now: int | None = None) -> str:
    """A signed ES256 bearer token. The key is read by openssl, never by us."""
    issued = int(time.time()) if now is None else now
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    claims = {
        "iss": issuer,
        "iat": issued,
        "exp": issued + TOKEN_LIFETIME,
        "aud": "appstoreconnect-v1",
    }
    signing_input = f"{_b64(json.dumps(header).encode())}.{_b64(json.dumps(claims).encode())}"
    signed = subprocess.run(
        ["openssl", "dgst", "-sha256", "-sign", str(key_file)],
        input=signing_input.encode(),
        capture_output=True,
        check=True,
    )
    return f"{signing_input}.{_b64(der_to_raw(signed.stdout))}"


class Refused(SystemExit):
    """App Store Connect answered with an HTTP error.

    Still a `SystemExit` with the same message, so every caller that stops on a
    refusal stops exactly as it always did. What it adds is the status, for the
    one caller that must not stop on every refusal: `submit_build.py` waits up
    to an hour on Apple after an upload has been accepted, and a 503 in that
    hour is a reason to ask again, where a 403 is a reason to stop and say so.
    """

    def __init__(self, method: str, path: str, status: int, detail: str) -> None:
        super().__init__(f"{method} {path} -> HTTP {status}\n{detail}")
        self.status = status


def transient(error: BaseException) -> bool:
    """Whether a failed App Store Connect read is worth asking again.

    A 429 or a 5xx is Apple briefly unable to answer, and so is a connection
    that dropped or timed out. A 401, 403 or 404 will answer the same way in
    forty-five seconds, and an hour of asking would only bury it.
    """
    if isinstance(error, Refused):
        return error.status == 429 or error.status >= 500
    return isinstance(error, OSError)


def first_line(error: BaseException) -> str:
    return (str(error).strip().splitlines() or [type(error).__name__])[0]


class Client:
    """GET-only. There is no post, put or patch here, by design."""

    def __init__(self) -> None:
        require_key(
            KEY_PATH,
            "It is the Developer key every read here uses, downloadable once from "
            "App Store Connect > Users and Access > Integrations.",
        )
        self.bearer = token(ISSUER_ID, KEY_ID, KEY_PATH)

    def get(self, path: str) -> dict:
        request = urllib.request.Request(
            API + path, headers={"Authorization": f"Bearer {self.bearer}"}
        )
        try:
            with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
                return json.load(response)
        except urllib.error.HTTPError as error:
            detail = error.read().decode(errors="replace")[:400]
            raise Refused("GET", path, error.code, detail)


# The marks this product may not use, and the one place it must.
#
# `AGENTS.md` makes this a non-negotiable, and it is not an abstract rule: three
# 4.1(a) Copycats rejections came off this app record. The August 2026 sweep
# removed the terms from the app, the widget and the website, and from the iOS
# listing — and missed the macOS listing entirely, which then sat live on the
# store carrying `F1,Formula 1` in its keywords for another nine days. Nothing
# pointed at it, because nothing was looking.
#
# `\bf1\b` rather than a substring: `f1` inside a URL is a match worth seeing,
# but `confirm` is not.
MARKS = re.compile(r"\bf1\b|\bformula\s*(?:1|one)\b", re.I)

# The trademark disclaimer has to name the marks to disclaim them. It is the
# only sanctioned use, and it is matched as a whole phrase so that dropping it
# into a description does not launder the rest of the text.
MARKS_ALLOWED = "trademarks of Formula One Licensing"


def trademark_hits(value: object) -> list[str]:
    """The owned terms in one field, lowercased and deduplicated.

    Returns them rather than a boolean because which term appeared is the whole
    diagnosis: `formula 1` in a keyword list is a different mistake from `f1` in
    a support URL, and a caller that only knows "something matched" has to go and
    look anyway.
    """
    if not isinstance(value, str) or MARKS_ALLOWED in value:
        return []
    return sorted({hit.lower() for hit in MARKS.findall(value)})


def _text(value: object) -> str:
    """Blank, null and whitespace are the same answer: nothing is filled in."""
    return str(value).strip() if value is not None else ""


def screenshot_families(platform: str, sets: list[dict]) -> dict[str, int | None]:
    """How many screenshots each device family has, for this platform's families.

    Counts images rather than sets. An empty set is exactly what App Store
    Connect leaves behind when an upload fails, and a declared-but-empty slot is
    refused at the end of a submission rather than the start.

    `None` means a set exists whose images could not be counted, which is not the
    same as none and must never be chased: `meta.paging` is only populated when
    the request asks to include the screenshots, so a caller that forgets would
    otherwise manufacture a problem that is not there.
    """
    counts: dict[str, int | None] = {name: 0 for name, _ in FAMILIES.get(platform, ())}
    for entry in sets:
        display = entry["display"] or ""
        for name, prefix in FAMILIES.get(platform, ()):
            if not display.startswith(prefix):
                continue
            if entry["count"] is None:
                counts[name] = None
            elif counts[name] is not None:
                counts[name] += entry["count"]
    return counts


def _screenshot_sets(client: Client, localization_id: str) -> list[dict]:
    # `include=appScreenshots` is load-bearing: without it every set comes back
    # with no `meta.paging` and every count reads as unknown.
    response = client.get(
        f"/v1/appStoreVersionLocalizations/{localization_id}"
        "/appScreenshotSets?limit=50&include=appScreenshots"
    )
    sets = []
    for entry in response["data"]:
        paging = (
            ((entry.get("relationships") or {}).get("appScreenshots") or {}).get("meta") or {}
        ).get("paging") or {}
        sets.append(
            {
                "display": entry["attributes"].get("screenshotDisplayType"),
                "count": paging.get("total"),
            }
        )
    return sets


def find_app(get: "Callable[[str], dict]") -> dict:
    """This app's record, or a hard stop.

    Takes the caller's `get` so that a script writing with a different key can
    find the same record without a second copy of this lookup —
    `scripts/testflight_distribute.py` does exactly that. Absence is a
    programming error, not a state to report: there is one App Store record and
    every script here is about it.
    """
    apps = get("/v1/apps?limit=200")["data"]
    app = next((a for a in apps if a["attributes"].get("bundleId") == BUNDLE_ID), None)
    if not app:
        raise SystemExit(f"no App Store Connect record for {BUNDLE_ID}")
    return app


# The Xcode Cloud product lookup lived here: `ci_products`, `select_ci_product`
# and `find_ci_product`, which found this app's product id by the app it builds
# rather than by its name, because a product seized by the Create Workflow
# wizard wears the other project's name. The Xcode Cloud delivery path was
# removed on 2026-09-09 and `scripts/ci_health.py` with it, and `testflight_distribute`
# stopped asking a run which commit it built, so nothing called them. What they
# knew — that `GET /v1/ciProducts` is a cache that lies in both directions, and
# that a listed id which 404s is a ghost indistinguishable from a second
# claimant — is in `docs/guides/building.md` and in the history of this file.


def builds_path(app_id: str, platform: str) -> str:
    """Every build of this app on one platform.

    The platform filter is not a convenience. One record covers macOS and iOS
    under Universal Purchase, so without it this returns both interleaved by
    date and the newest upload is as likely to be a Mac build — measured on this
    app, 8 unfiltered against 4 filtered.

    One page of the collection, not the collection: read it with `all_pages`.
    """
    return f"/v1/builds?filter[app]={app_id}&filter[preReleaseVersion.platform]={platform}&limit=200"


# How many items a paged read may gather before it is refused. Far past any
# record this app will hold, so reaching it means a cursor that does not end.
PAGE_CEILING = 5000


def all_pages(get: "Callable[[str], dict]", path: str) -> dict:
    """Every page of one collection: its `data` and its `included`, in order.

    **The first page was being read as the whole answer.** Every build read
    here asked for `limit=200` and stopped, which is true only while a platform
    holds fewer. Past that, `highest_build` undercounts — a number Apple then
    refuses after the archive — and `newest_build` picks from an arbitrary
    slice, because `/v1/builds` answers in no dependable order and refuses
    `sort` (FunMax measured two reads minutes apart returning different sets).

    The cursor is followed to its end or the read is refused. Stopping at a
    ceiling and returning what had arrived would be the truncation this exists
    to remove, so a runaway cursor is a hard stop, and so is a `next` link to
    anywhere but the API this signs tokens for.
    """
    data: list[dict] = []
    included: list[dict] = []
    while True:
        page = get(path)
        data.extend(page.get("data") or [])
        included.extend(page.get("included") or [])
        following = (page.get("links") or {}).get("next")
        if not following:
            return {"data": data, "included": included}
        if len(data) >= PAGE_CEILING:
            raise SystemExit(
                f"{path} was still paging after {len(data)} items; refusing a partial answer"
            )
        if not following.startswith(API + "/"):
            raise SystemExit(f"{path} offered a next page outside {API}: {following}")
        path = following[len(API):]


def platform_builds(get: "Callable[[str], dict]", app_id: str, platform: str) -> list[dict]:
    """One platform's builds, cut down to the four fields anything here asks for."""
    return [
        {
            "id": build["id"],
            "version": build["attributes"]["version"],
            "expired": build["attributes"]["expired"],
            "uploaded": build["attributes"]["uploadedDate"],
        }
        for build in all_pages(get, builds_path(app_id, platform))["data"]
    ]


def train_builds(get: "Callable[[str], dict]", app_id: str, platform: str) -> dict[str, set[str]]:
    """Which build numbers each marketing version on this platform already holds.

    The question a release has to ask before it builds anything. **A spent
    `(version, build)` pair does not fail the build** — it compiles, archives,
    exports, goes green, and dies minutes later at "Preparing build for App
    Store Connect failed", by email, after every expensive step has succeeded.

    Two things make "what is spent" different from "what is the highest number".
    **An expired build still occupies its number** — it stops launching, it does
    not free anything — so this reads every build rather than the live ones.
    And **a cancelled run consumed its number exactly as a delivered one did** —
    the holes in this app's trains were made that way, by Xcode Cloud, before
    that path was removed — which is why "next number" and "next free number" are
    different questions.

    `include=preReleaseVersion` is what joins a build to its train. The filtered
    collection accepts that include; `/v1/apps/{id}/builds` answers HTTP 400 for
    it. See docs/guides/building.md.
    """
    # `builds_path` already carries the platform filter and the limit; this
    # adds the join and nothing else. Every page carries its own `included`,
    # which `all_pages` gathers beside the data.
    response = all_pages(get, builds_path(app_id, platform) + "&include=preReleaseVersion")
    trains = {
        item["id"]: item["attributes"]["version"]
        for item in response.get("included") or []
        if item["type"] == "preReleaseVersions"
    }

    spent: dict[str, set[str]] = {}
    for build in response["data"]:
        linked = ((build.get("relationships") or {}).get("preReleaseVersion") or {}).get("data")
        # A build with no train is not a build this can reason about, and
        # guessing which version it belongs to is how a real collision gets
        # reported as free.
        if not linked or linked["id"] not in trains:
            continue
        spent.setdefault(trains[linked["id"]], set()).add(build["attributes"]["version"])
    return spent


def highest_build(get: "Callable[[str], dict]", app_id: str) -> int:
    """The highest build number App Store Connect holds for this app, on either platform.

    **The next build number is this plus one, and App Store Connect is the
    authority because it is the thing that enforces the rule.** CFBundleVersion
    has to increase across every upload of the app, both platforms together
    under Universal Purchase, and until 2026-09-05 the counter lived in the
    project file: every upload was a commit on `main` whose only job was to
    remember the last number. Twenty of those since 2026-08-22, three for
    builds Apple never received. Asking the record instead costs one GET per
    platform and cannot drift from what Apple will accept.

    Every build counts, on both platforms and in every train, expired ones
    included — an expired build stops launching, it does not free its number.
    The record still holds two bands: the run numbers Xcode Cloud uploaded
    before it was removed, 1 through 125, beside the 10000 band `release.sh` uses. The
    maximum is the maximum; nothing here knows or cares which path produced it.

    An app record with no builds at all is refused rather than answered with
    zero: the first number of a fresh app is a decision, and this app's bands
    are already spoken for. See docs/guides/building.md.
    """
    numbers: list[int] = []
    for flag in PLATFORM_FLAGS.values():
        for build in platform_builds(get, app_id, flag):
            number = build["version"]
            if not number.isdigit():
                raise SystemExit(
                    f"build {number!r} on {flag} is not a whole number, so nothing follows it"
                )
            numbers.append(int(number))
    if not numbers:
        raise SystemExit("App Store Connect holds no builds at all; refusing to guess a first number")
    return max(numbers)


def next_build(
    get: "Callable[[str], dict]",
    sleep: "Callable[[float], None]",
    clock: "Callable[[], float]",
) -> int:
    """The number after the highest App Store Connect holds, asking again if it does not answer.

    **A read that fails transiently is asked again, then named.** This runs
    before any tag is claimed, so nothing is spent by a failure here, but on
    2026-10-13 one timed-out read ended `Ship iOS` #20 with a bare traceback and
    no build for that commit. What `transient` refuses stops at once, and
    NEXT_BUILD_DEADLINE bounds the whole question. Progress goes to stderr:
    stdout carries the number and nothing else.
    """
    started = clock()
    deadline = started + NEXT_BUILD_DEADLINE

    def read(path: str) -> dict:
        if clock() >= deadline:
            raise TimeoutError(f"the {NEXT_BUILD_DEADLINE:.0f}-second deadline passed")
        return get(path)

    for attempt in range(1, NEXT_BUILD_ATTEMPTS + 1):
        try:
            return highest_build(read, find_app(read)["id"]) + 1
        except (Refused, OSError) as error:
            if not transient(error):
                raise
            pause = NEXT_BUILD_PAUSE * attempt
            if attempt == NEXT_BUILD_ATTEMPTS or clock() + pause >= deadline:
                raise SystemExit(
                    f"App Store Connect did not answer after {attempt} attempts in "
                    f"{clock() - started:.0f} seconds ({first_line(error)}), "
                    "so no build number was chosen"
                ) from error
            print(
                f"App Store Connect did not answer ({first_line(error)}); "
                f"asking again (attempt {attempt} of {NEXT_BUILD_ATTEMPTS})",
                file=sys.stderr,
            )
            sleep(pause)
    raise AssertionError("NEXT_BUILD_ATTEMPTS is not positive")


def store_version(
    get: "Callable[[str], dict]", app_id: str, platform: str, version: str, states: set[str]
) -> dict | None:
    """This marketing version's store record on this platform once it is in one of `states`, else None.

    Two questions share this read. `closed_train` asks whether the version is
    still taking builds; `approved_build` asks which build the users got. Both
    are properties of the `appStoreVersions` record, not of the builds in the
    train, which is why `train_builds` cannot answer either. They ask about
    different states: `CLOSED` for the first, which includes approved but not
    yet released, and `SHIPPED` for the second, since only a version on the
    store has given anybody anything. A version still in review or preparing
    for submission keeps taking builds.

    The server filters by platform and version string, and the answer is
    filtered again here: a version shipped on the *other* platform only is
    not shipped on this one, and a filter the server quietly ignored would
    otherwise read every shipped version as this one.

    The answer carries `state` and `build` — the build number the version was
    submitted with, joined through `include=build`, or None when the record
    carries no build at all.
    """
    response = get(
        f"/v1/apps/{app_id}/appStoreVersions"
        f"?filter[platform]={platform}&filter[versionString]={version}&include=build&limit=10"
    )
    builds = {
        item["id"]: item["attributes"]["version"]
        for item in response.get("included") or []
        if item["type"] == "builds"
    }
    for record in response["data"]:
        attributes = record["attributes"]
        if attributes.get("platform") != platform or attributes.get("versionString") != version:
            continue
        state = attributes.get("appVersionState") or attributes.get("appStoreState")
        if state not in states:
            continue
        linked = ((record.get("relationships") or {}).get("build") or {}).get("data")
        return {
            "state": state,
            "build": builds.get(linked["id"]) if linked else None,
        }
    return None


def closed_train(get: "Callable[[str], dict]", app_id: str, platform: str, version: str) -> str | None:
    """The `appStoreState` that has closed this marketing version to new builds, or None.

    The other half of the question `train_builds` answers. **A free build number
    in an approved version does not fail the build either.** Once a version is
    approved its train is closed (`CLOSED`), and `altool` refuses the package with
    `90186 Invalid Pre-Release Train` — after the tests, the archive and the
    export. Publish iOS builds 18, 19 and 20 on 2026-09-05 each learned this
    the expensive way, shipping 1.1.2 the day after 1.1.2 was approved, and
    left three bump commits on `main` for builds Apple never saw.
    """
    closed = store_version(get, app_id, platform, version, CLOSED)
    return closed["state"] if closed else None


def approved_build(get: "Callable[[str], dict]", app_id: str, platform: str, version: str) -> str | None:
    """The build number this version reached the store with, or None if it has not reached it.

    This is what the `PLATFORM/vX.Y.Z` tag marks — the commit users actually
    got — and the fact only App Store Connect knows. The bare `vX.Y.Z` tags up
    to 1.1.3 mark the *first* upload of a train, which is a different commit
    whenever a train held more than one build: `v1.1.2` points at build 10003
    and the build on sale is 10012. `scripts/tag_approved.py` asks this and
    writes the tag on `build/N`'s commit.

    A shipped version that carries no build is a contradiction, not an
    absence — nothing reaches the store without one — so it stops here rather
    than reporting the version as unshipped.
    """
    shipped = store_version(get, app_id, platform, version, SHIPPED)
    if shipped is None:
        return None
    if shipped["build"] is None:
        raise SystemExit(
            f"{platform} {version} is {shipped['state']} and carries no build, which cannot be; "
            "the record is not one this can tag from"
        )
    return shipped["build"]


def live_builds(builds: list[dict]) -> list[dict]:
    """The builds a tester could install, most recently uploaded first.

    By upload date, never by build number. Two upload paths feed this one app
    record and their number bands are kept apart deliberately — `release.sh`
    counts from 10000, Xcode Cloud uses its run number — so the larger number is
    routinely the *older* build. See docs/guides/building.md.

    Expired builds are dropped rather than ranked last. A TestFlight build stops
    launching 90 days after upload, so an expired one is not a worse answer to
    "what can they install", it is not an answer.
    """
    return sorted((b for b in builds if not b["expired"]), key=lambda b: b["uploaded"], reverse=True)


def newest_build(builds: list[dict]) -> dict | None:
    """The most recently uploaded installable build, or None if there is none."""
    live = live_builds(builds)
    return live[0] if live else None


def groups_holding(get: "Callable[[str], dict]", build_id: str) -> set[str]:
    """Which tester groups actually hold this build.

    `GET /v1/betaGroups/{id}/builds` answers an empty list for an internal group
    whether or not the build is in it, so it distinguishes nothing and looks
    like a working substitute for this. Going the other way round is forbidden
    outright: `GET /v1/builds/{id}/betaGroups` allows CREATE and DELETE only. It
    has to be an *include* on the build, which is what this is.
    """
    return {g["id"] for g in get(f"/v1/builds/{build_id}?include=betaGroups").get("included") or []}


def tester_groups(get: "Callable[[str], dict]", app_id: str) -> list[dict]:
    """The app's tester groups and how many testers each holds.

    **App-wide, not per-platform.** A group takes an iOS build and a Mac build
    alike, so this is fetched once for the whole section rather than inside
    `distribution` — which is where it lived while the report covered one
    platform, and where a second platform would have made it fetch and print the
    same groups twice.
    """
    groups = []
    for group in get(f"/v1/apps/{app_id}/betaGroups?limit=50")["data"]:
        # `meta.paging.total` rather than counting the page: an external group
        # may hold thousands of testers and the count is the only part used.
        paging = get(f"/v1/betaGroups/{group['id']}/betaTesters?limit=200")["meta"]["paging"]
        groups.append(
            {
                "name": group["attributes"]["name"],
                "internal": group["attributes"]["isInternalGroup"],
                "testers": paging["total"],
            }
        )
    return groups


def distribution(get: "Callable[[str], dict]", app_id: str, platform: str) -> dict:
    """Which build the testers can install on one platform, and how far behind.

    There is no cheap query for this and the expense is the point. Delivery is a
    command somebody runs, so "the newest build reaches nobody" is the ordinary
    state after every single push — warning about it would leave this report
    permanently red, which is the same as having no warning at all and takes the
    exit code down with it. The fact worth printing is the one nothing else
    shows: which build the testers *do* have.

    So walk the installable builds newest-first and stop at the first one any
    group holds. That is one request per undistributed build, which is the price
    of the group's own build list being useless — and it is per platform, so
    covering both doubles it. Ten each is still cheap.

    `uploaded` counts every build including the expired ones, and exists so that
    "no build has been uploaded" and "every build has expired" cannot be
    reported as each other. They arrive here as the same `newest: None`.
    """
    builds = platform_builds(get, app_id, platform)
    live = live_builds(builds)
    walked = live[:DISTRIBUTION_WALK]
    behind, held = None, None
    for index, build in enumerate(walked):
        if groups_holding(get, build["id"]):
            behind, held = index, build
            break

    return {
        "platform": platform,
        "uploaded": len(builds),
        "newest": live[0]["version"] if live else None,
        "installable": held["version"] if held else None,
        "behind": behind,
        "searched": len(walked) if held is None else behind + 1,
        # Distinguishes "nobody has been given anything in a fortnight" from
        # "nothing has ever been delivered", which read identically otherwise.
        "truncated": held is None and len(live) > DISTRIBUTION_WALK,
    }


def installable_phrase(entry: dict) -> str:
    """The one line this section exists to print, for one platform.

    "nothing" is an answer and is written as one. A dash or a blank here reads as
    missing data, and the state it would be hiding — every tester stuck without
    an installable build — is precisely what this is for.
    """
    newest, version, behind = (
        entry["newest"],
        entry["installable"],
        entry["behind"],
    )
    if version is None:
        if newest is None:
            # A platform with no builds and a platform whose builds have all
            # aged out both land here, and they are not the same thing to
            # anybody trying to fix it.
            return "nothing — every build has expired" if entry["uploaded"] else "nothing — no build exists"
        if entry["truncated"]:
            return f"nothing — none of the newest {entry['searched']} builds is in a group"
        return f"nothing — no build is in a group ({entry['searched']} checked)"
    if behind == 0:
        return f"build {version} — the newest"
    return f"build {version}, {behind} build{'' if behind == 1 else 's'} behind build {newest}"


def submission_items(get: "Callable[[str], dict]", submission_id: str) -> list[str]:
    """The state of each thing inside one review submission.

    A submission is a container, not a single object: a version, and optionally
    custom product pages, app events and experiments, each reviewed on its own.
    The submission's own `state` says the whole thing has unresolved issues —
    only the item states say which part Apple actually refused.

    Fetched per submission rather than read off `include=items` on the
    collection, where the inline list pages at ten and would silently drop the
    rest. A submission big enough to truncate is exactly the one whose item
    states are worth reading.
    """
    items = get(f"/v1/reviewSubmissions/{submission_id}/items?limit=50")["data"]
    return [item["attributes"]["state"] for item in items]


def item_states(states: list[str]) -> str:
    """How the item states read on one line.

    Tallied rather than listed because the API gives an item no name of its
    own — its id is an opaque blob — so three lines reading `REJECTED` would
    say nothing three times. What can be said is how many, and of what.
    """
    if not states:
        return "no items"
    if len(states) == 1:
        return states[0]
    return ", ".join(f"{states.count(state)} {state}" for state in dict.fromkeys(states))


def gather(client: Client) -> dict:
    """Everything the report needs, as plain data. No password ever enters it."""
    app = find_app(client.get)
    attributes = app["attributes"]
    report: dict = {
        "app": {
            "id": app["id"],
            "name": attributes.get("name"),
            "bundleId": attributes.get("bundleId"),
            "primaryLocale": attributes.get("primaryLocale"),
            "contentRights": attributes.get("contentRightsDeclaration"),
        },
        "categories": {"primary": None, "secondary": None},
        "ageRating": None,
        "versions": [],
        "submissions": [],
        "testflight": None,
    }

    info = client.get(
        f"/v1/apps/{app['id']}/appInfos?include=primaryCategory,secondaryCategory,appInfoLocalizations"
    )
    # More than one `appInfo` exists while a version is in flight — one live, one
    # being edited. The live one is what the store shows, so it is the one worth
    # reporting; a rejected edit is reported through its version instead.
    live = next(
        (i for i in info["data"] if i["attributes"].get("state") == "READY_FOR_DISTRIBUTION"),
        None,
    ) or (info["data"][0] if info["data"] else None)
    # **The edited record is reported too, where it differs.** Name and subtitle are
    # app-wide, so a rename sits here and not on any version, and reporting only the live
    # record makes a rename that shipped six days ago look like it never happened — which
    # is exactly backwards when the rename is what a rejection asked for. The live value
    # stays the headline; the pending one is shown beside it.
    editable = next((i for i in info["data"] if i is not live), None)
    app_locales: dict[str, dict] = {}
    app_pending: dict[str, dict] = {}
    if live:
        included = {(i["type"], i["id"]): i for i in info.get("included") or []}
        relationships = live.get("relationships") or {}
        for key in ("primaryCategory", "secondaryCategory"):
            # A category's id is its name — "SPORTS", "GAMES" — so the link is
            # the whole answer.
            linked = (relationships.get(key) or {}).get("data")
            report["categories"][key.replace("Category", "")] = linked["id"] if linked else None
        report["ageRating"] = live["attributes"].get("appStoreAgeRating")
        for linked in (relationships.get("appInfoLocalizations") or {}).get("data") or []:
            entry = included.get(("appInfoLocalizations", linked["id"]))
            if entry:
                app_locales[entry["attributes"]["locale"]] = entry["attributes"]

    if editable:
        included = {(i["type"], i["id"]): i for i in info.get("included") or []}
        for linked in ((editable.get("relationships") or {}).get("appInfoLocalizations") or {}).get("data") or []:
            entry = included.get(("appInfoLocalizations", linked["id"]))
            if entry:
                app_pending[entry["attributes"]["locale"]] = entry["attributes"]

    versions = client.get(
        f"/v1/apps/{app['id']}/appStoreVersions?limit=20"
        "&include=appStoreVersionLocalizations,build"
    )
    included = {(i["type"], i["id"]): i for i in versions.get("included") or []}
    # Which platforms have ever reached the store, worked out before the walk
    # below throws the older versions away.
    shipped_platforms = {
        v["attributes"].get("platform")
        for v in versions["data"]
        if v["attributes"].get("appStoreState") in SHIPPED
    }
    seen_platforms: set[str] = set()
    for version in versions["data"]:
        platform = version["attributes"].get("platform")
        # The list arrives newest first, so the first version seen for a
        # platform is its current one; older ones are history and reporting them
        # would bury the two lines that matter under a changelog.
        if platform in seen_platforms:
            continue
        seen_platforms.add(platform)

        relationships = version.get("relationships") or {}
        build = (relationships.get("build") or {}).get("data")
        entry = {
            "id": version["id"],
            "platform": platform,
            "string": version["attributes"].get("versionString"),
            "state": version["attributes"].get("appStoreState"),
            "releaseType": version["attributes"].get("releaseType"),
            "created": version["attributes"].get("createdDate"),
            # Whether this is the first version of the app *on this platform*.
            # Under Universal Purchase one record covers macOS and iOS, so the
            # app being on sale says nothing about whether this platform is.
            "first": platform not in shipped_platforms,
            "build": (included.get(("builds", build["id"])) or {}).get("attributes", {}).get("version")
            if build
            else None,
            "listing": [],
            "review": None,
        }
        for linked in (relationships.get("appStoreVersionLocalizations") or {}).get("data") or []:
            localization = included.get(("appStoreVersionLocalizations", linked["id"]))
            if not localization:
                continue
            fields = dict(localization["attributes"])
            # Name, subtitle and privacy policy belong to the app rather than
            # the version and are edited on a different page. Merged here
            # because nobody thinks of them as separate when asking whether a
            # locale is finished.
            live_fields = app_locales.get(fields["locale"]) or {}
            fields.update({k: v for k, v in live_fields.items() if k != "locale"})
            pending = app_pending.get(fields["locale"]) or {}
            fields["pending"] = {
                k: v for k, v in pending.items() if k != "locale" and v != live_fields.get(k)
            }
            fields["screenshots"] = screenshot_families(
                platform, _screenshot_sets(client, localization["id"])
            )
            entry["listing"].append(fields)

        # 200 with a null body, not a 404, when nobody has filled the page in.
        detail = client.get(f"/v1/appStoreVersions/{version['id']}/appStoreReviewDetail")["data"]
        if detail:
            entry["review"] = {k: detail["attributes"].get(k) for k in REVIEW_FIELDS}
            entry["review"]["demoAccountPasswordSet"] = bool(
                _text(detail["attributes"].get("demoAccountPassword"))
            )
        report["versions"].append(entry)

    report["submissions"] = [
        {
            "platform": s["attributes"].get("platform"),
            "state": s["attributes"].get("state"),
            "submitted": (s["attributes"].get("submittedDate") or "")[:10] or None,
            "items": submission_items(client.get, s["id"]),
        }
        for s in client.get(f"/v1/apps/{app['id']}/reviewSubmissions?limit=20")["data"]
    ]
    report["testflight"] = {
        "groups": tester_groups(client.get, app["id"]),
        "platforms": [distribution(client.get, app["id"], p) for p in TESTFLIGHT_PLATFORMS],
    }
    return report


def attention(report: dict) -> list[str]:
    """What is waiting on a person, most urgent first.

    Only what this report can see. App Privacy and price/availability are absent
    because they are unreadable, not because they are done, and a rejection's
    reasons are absent because Apple does not put them in the API.
    """
    found: list[str] = []

    for version in report["versions"]:
        platform, name, state = version["platform"], version["string"], version["state"]
        if state not in WORKING:
            continue
        if state == "PENDING_DEVELOPER_RELEASE":
            found.append(f"{platform} {name} is approved and waiting for you to release it")
            continue
        if state in ("REJECTED", "METADATA_REJECTED", "INVALID_BINARY"):
            found.append(
                f"{platform} {name} is {state}: what App Review said is in Resolution Center, "
                "not in this API"
            )
        if not version["build"]:
            found.append(f"{platform} {name} has no build attached")

        for fields in version["listing"]:
            locale = fields["locale"]
            empty = [label for key, label in REQUIRED_TEXT if not _text(fields.get(key))]
            if not _text(fields.get("privacyPolicyUrl")):
                empty.append("privacy policy URL")
            # **Only for a platform that has already shipped.** "What's New in
            # This Version" describes a change from a version somebody has, so
            # Apple refuses it outright on a first release — `PATCH` answers
            # `409 STATE_ERROR: Attribute 'whatsNew' cannot be edited at this
            # time`, measured on iOS 1.1.2 on 2026-08-22. This asked for it
            # anyway, reasoning that the app had been on sale since 1.0.13 —
            # true, and about macOS. One record covers both platforms and the
            # field does not, so the line could never be actioned by anybody.
            if not version["first"] and not _text(fields.get("whatsNew")):
                empty.append("what's new")
            if empty:
                found.append(f"{platform} {name} {locale}: {', '.join(empty)} empty")
            bare = [n for n, count in (fields.get("screenshots") or {}).items() if count == 0]
            if bare:
                found.append(f"{platform} {name} {locale}: no {' or '.join(bare)} screenshots")

            # The owned terms, in the copy a reviewer reads. This section walks
            # the newest version per platform and nothing older, which is what
            # keeps this from going permanently red: a shipped version's words
            # are history and cannot be edited anyway, so once a newer version
            # carries the fix the old one stops being reported. The pending
            # name and subtitle are checked with it, since a listing is what a
            # 4.1(a) reviewer sees rather than any one page of it.
            pending = fields.get("pending") or {}
            staged = {
                key: value
                for key, value in fields.items()
                if key not in ("locale", "pending", "screenshots")
            }
            staged.update(pending)
            marks = sorted({
                hit for value in staged.values() for hit in trademark_hits(value)
            })
            if marks:
                found.append(
                    f"{platform} {name} {locale}: listing uses {', '.join(marks)} — "
                    "owned terms, and this is the surface 4.1(a) is judged on"
                )

            # **What the store shows today, which is a different question with a
            # different answer.** `name` and `subtitle` belong to the app rather
            # than the version, so a staged fix for either reaches the public
            # page only when some version is approved.
            #
            # This used to be one check, with the pending value merged over the
            # live one — and the merge silently masked exactly the case it was
            # meant to cover. `No Spoilers F1` and `F1 race weekend schedule`
            # were the live name and subtitle on 2026-08-25, read off the public
            # page, while the clean rename sat pending behind four consecutive
            # iOS rejections and this report called the listing clean the whole
            # time. That is the failure `listing/README.md` was written about,
            # one field further along.
            #
            # The masking was deliberate and its reason has expired: it said the
            # line "cannot be actioned and never goes away". It can — the same
            # pending name rides on *any* platform's next approval, and macOS is
            # a version away from clearing it. So it is reported, and worded so
            # that what to do about it is the point.
            #
            # A mark the staged value keeps is left to the check above rather
            # than said twice.
            live = sorted({
                hit
                for key, value in fields.items()
                if key in pending
                for hit in trademark_hits(value)
                if hit not in trademark_hits(pending[key])
            })
            if live:
                found.append(
                    f"{platform} {name} {locale}: the store still shows "
                    f"{', '.join(live)} — the fix is staged and reaches the public "
                    "page only when a version is approved"
                )

        review = version["review"]
        if review is None:
            found.append(f"{platform} {name} has no App Review contact details")
        else:
            missing = [label for key, label in CONTACT if not _text(review.get(key))]
            if missing:
                found.append(f"{platform} {name} App Review contact is missing {', '.join(missing)}")
            if review.get("demoAccountRequired") and not review.get("demoAccountPasswordSet"):
                found.append(
                    f"{platform} {name} says a demo account is required and has no password set"
                )
            notes = sorted(set(trademark_hits(review.get("notes"))))
            if notes:
                found.append(
                    f"{platform} {name} App Review notes use {', '.join(notes)} — "
                    "the reviewer reads these first"
                )

    for submission in report["submissions"]:
        if submission["state"] == "UNRESOLVED_ISSUES":
            found.append(
                f"the {submission['platform']} submission of {submission['submitted']} is still "
                "UNRESOLVED_ISSUES: answer it in Resolution Center or withdraw it"
            )

    # Testers being behind is not a problem — with delivery a manual command it
    # is the normal state, and saying so every time would make this section
    # noise. That is doubly true now the section covers two platforms: a naive
    # port would have printed the same false alarm twice per push. Only being
    # able to install *nothing* is a failure, and each of these is a different
    # way of arriving at it.
    testflight = report["testflight"]

    # Said once. The groups are app-wide, so "there is nobody to deliver to" is
    # one fact about the app rather than one per platform.
    if not testflight["groups"]:
        found.append("there is no TestFlight group, so no build of either platform can reach anybody")
    elif not any(group["testers"] for group in testflight["groups"]):
        found.append("every TestFlight group is empty, so handing a build over would reach nobody")

    for entry in testflight["platforms"]:
        platform = entry["platform"]
        if entry["newest"] is None:
            # Two states arrive here identically and mean opposite things: a
            # platform nothing has ever been built for, and one whose builds
            # have aged out. Reporting the first as the second would send
            # somebody looking for a build that never existed.
            if entry["uploaded"]:
                found.append(
                    f"every {platform} TestFlight build has expired — "
                    "they stop launching after 90 days"
                )
            else:
                found.append(
                    f"App Store Connect holds no {platform} build at all, though every Xcode "
                    "Cloud run archives one"
                )
        elif entry["installable"] is None and not entry["truncated"]:
            found.append(
                f"no {platform} build is in a tester group, so testers can install nothing: "
                f"scripts/testflight_distribute.py --platform {platform_flag(platform)} --apply "
                "hands over the newest"
            )
    # A truncated walk is deliberately *not* one of these. It means the search
    # ran out, not that the answer is nothing — and on 2026-08-17 that
    # distinction was real: the macOS build a group held sat one past the end of
    # a ten-build walk, so this line would have declared a platform undelivered
    # while its testers had something to install. Flagging it anyway would also
    # smuggle in the warning this section refuses to make, since "the last
    # delivery is further back than the walk" is being behind, measured in
    # DISTRIBUTION_WALK. The section prints the truncation; NEEDS YOU does not
    # claim what it did not establish.
    return found


def _row(label: str, value: object, note: str = "", indent: int = 2) -> str:
    shown = _text(value) or "—"
    shown = " ".join(shown.split())
    if len(shown) > 52:
        shown = shown[:49] + "..."
    # The label column is a fixed width whatever the indent, so rows at the same
    # level line up. `testers can install` is exactly 19 and sets it.
    return f"{' ' * indent}{label:<19} {shown}{f'   {note}' if note else ''}"


def render(report: dict) -> str:
    app = report["app"]
    lines = [
        f"App        {app['name']} ({app['id']})",
        f"           {app['bundleId']} — one record, both platforms",
        "",
        "APP INFORMATION",
        _row("primary category", report["categories"]["primary"]),
        _row("secondary", report["categories"]["secondary"], "optional"),
        _row("content rights", report["app"]["contentRights"]),
        _row("age rating", report["ageRating"]),
    ]

    for version in report["versions"]:
        state = version["state"]
        meaning = WORKING.get(state) or WAITING.get(state) or ("on sale" if state == "READY_FOR_SALE" else "")
        held = f"build {version['build']}" if version["build"] else "no build attached"
        lines.append("")
        lines.append(f"{version['platform']}  {version['string']}  {state}  ({meaning})  {held}")
        for fields in version["listing"]:
            lines.append(f"  listing {fields['locale']}")
            for key, label, note in (
                ("name", "name", ""),
                ("subtitle", "subtitle", "optional"),
                ("privacyPolicyUrl", "privacy policy", ""),
                ("description", "description", ""),
                ("keywords", "keywords", ""),
                ("supportUrl", "support URL", ""),
                ("promotionalText", "promotional text", "optional"),
                ("whatsNew", "what's new", ""),
            ):
                lines.append(_row(label, fields.get(key), note))
                # An app-wide edit waiting on the next release. Named rather than
                # substituted: the top line is still what the store says today.
                if key in (fields.get("pending") or {}):
                    lines.append(_row("", fields["pending"][key], "pending, ships with this version"))
            for name, count in (fields.get("screenshots") or {}).items():
                shown = "?" if count is None else ("none" if count == 0 else str(count))
                lines.append(_row(f"{name} screenshots", shown))
        review = version["review"] or {}
        for key, label in CONTACT:
            lines.append(_row(f"contact {label}", review.get(key)))
        if version["review"]:
            demo = (
                f"{review.get('demoAccountName') or 'no account'}, "
                f"password {'set' if review.get('demoAccountPasswordSet') else 'NOT set'}"
                if review.get("demoAccountRequired")
                else "not required"
            )
        else:
            demo = None
        lines.append(_row("demo account", demo))
        lines.append(_row("review notes", review.get("notes"), "optional"))

    lines.append("")
    lines.append("SUBMISSIONS")
    if report["submissions"]:
        for submission in report["submissions"]:
            lines.append(
                f"  {submission['platform']:<8} {submission['state']:<20} "
                f"{submission['submitted'] or '—'}  {item_states(submission['items'])}"
            )
    else:
        lines.append("  none")

    testflight = report["testflight"]
    lines.append("")
    lines.append("TESTFLIGHT")
    # Above the platforms rather than inside one of them, because a group holds
    # builds of both and printing it twice would imply two sets of testers.
    if testflight["groups"]:
        for group in testflight["groups"]:
            count = group["testers"]
            lines.append(
                _row(
                    "tester group",
                    f"{group['name']} ({'internal' if group['internal'] else 'external'})",
                    f"{count} tester{'' if count == 1 else 's'}",
                )
            )
    else:
        lines.append(_row("tester group", "none"))
    for entry in testflight["platforms"]:
        lines.append(f"  {entry['platform']}")
        lines.append(_row("newest build", entry["newest"], indent=4))
        lines.append(_row("testers can install", installable_phrase(entry), indent=4))

    lines.append("")
    lines.append("NOT VISIBLE HERE")
    lines.append(_row("app privacy", "unknown", "no API endpoint exists; use the browser"))
    lines.append(_row("price, territories", "unknown", "App Manager key only"))
    lines.append(_row("rejection reasons", "unknown", "Resolution Center only"))

    found = attention(report)
    lines.append("")
    if found:
        lines.append("NEEDS YOU")
        for item in found:
            lines.append(f"  ! {item}")
    else:
        lines.append("Nothing this report can see is waiting on you.")
    return "\n".join(lines)


# What `--spent`, `--train` and `--approved` mean to a shell caller, which
# cannot tell one non-zero exit from another. `SystemExit("message")` exits 1
# for a missing key, an HTTP error or an unreadable answer, so 1 has to mean
# "the check did not run" and the answer "no" needs a code of its own. A
# release script that read a network failure as "the number is free" would
# build for ten minutes and be refused at upload, which is the exact outcome
# this check exists to prevent. `--next-build` has no "no": it prints a number
# and exits 0, or exits 1 having printed nothing a caller should use.
#
# **3 rather than 2, because argparse owns 2**: it exits 2 on a usage error of
# its own, so a mistyped flag would have arrived at the caller wearing the
# answer "that build number is taken". Refusing to release is the safe
# direction to be wrong in, which is exactly why it would never have been
# noticed.
SPENT_EXIT = 3


def _platform_flag_or_stop(platform: str) -> str:
    """The API spelling of a `--platform` flag, or a hard stop.

    `platform_flag` runs the other way — API spelling to flag — and the names
    differ by more than case, so the wrong direction resolves to a hard stop
    rather than to a wrong query.
    """
    if platform not in PLATFORM_FLAGS:
        raise SystemExit(
            f"unknown platform {platform!r} (expected one of {', '.join(sorted(PLATFORM_FLAGS))})"
        )
    return PLATFORM_FLAGS[platform]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--json", action="store_true", help="emit the report as JSON")
    parser.add_argument(
        "--spent",
        nargs=3,
        metavar=("PLATFORM", "VERSION", "BUILD"),
        help="ask whether App Store Connect would refuse one (version, build) pair on this "
        "platform — the number already used, or the version approved and its train closed — "
        f"and report nothing else. Exit 0 free, {SPENT_EXIT} spent, 1 the check failed.",
    )
    parser.add_argument(
        "--train",
        nargs=2,
        metavar=("PLATFORM", "VERSION"),
        help="ask only whether this version is still taking builds on this platform. "
        f"Exit 0 open, {SPENT_EXIT} closed, 1 the check failed. submit_build.py asks the same "
        "question, through closed_train, before it builds anything.",
    )
    parser.add_argument(
        "--next-build",
        action="store_true",
        help="print the next build number: the highest App Store Connect holds on either "
        "platform, in any train, expired builds included, plus one. Exit 0 with the number "
        "on stdout, 1 the check failed. `_version.sh: next_build_number` takes it from this.",
    )
    parser.add_argument(
        "--approved",
        nargs=2,
        metavar=("PLATFORM", "VERSION"),
        help="print the build number this version reached the store with. Exit 0 with the "
        f"number on stdout, {SPENT_EXIT} the version has not reached the store, 1 the check "
        "failed. `tag_approved.py` asks this to mark the commit users got.",
    )
    arguments = parser.parse_args([a for a in sys.argv[1:] if a != "--selftest"])

    questions = [
        name
        for name, asked in (
            ("--spent", arguments.spent),
            ("--train", arguments.train),
            ("--next-build", arguments.next_build),
            ("--approved", arguments.approved),
        )
        if asked
    ]
    if len(questions) > 1:
        raise SystemExit(f"{' and '.join(questions)} are {len(questions)} questions; ask one")

    if arguments.next_build:
        print(next_build(Client().get, time.sleep, time.monotonic))
        return 0

    if arguments.approved:
        platform, version = arguments.approved
        flag = _platform_flag_or_stop(platform)
        client = Client()
        app_id = find_app(client.get)["id"]
        build = approved_build(client.get, app_id, flag, version)
        if build is None:
            print(f"{platform} {version} has not reached the store")
            return SPENT_EXIT
        print(build)
        return 0

    if arguments.spent or arguments.train:
        platform, version = (arguments.spent or arguments.train)[:2]
        flag = _platform_flag_or_stop(platform)
        client = Client()
        app_id = find_app(client.get)["id"]
        # The train first: a closed train refuses every build number, so there
        # is nothing to compare when it is. `--train` stops here either way.
        state = closed_train(client.get, app_id, flag, version)
        if state:
            print(f"{platform} {version} is closed to new builds: it is {state}")
            return SPENT_EXIT
        if arguments.train:
            print(f"{platform} {version} is still taking builds")
            return 0
        build = arguments.spent[2]
        held = train_builds(client.get, app_id, flag)
        train = held.get(version, set())
        if build in train:
            print(f"{platform} {version} already holds build {build}")
            return SPENT_EXIT
        print(f"{platform} {version} holds {len(train)} build(s), none of them {build}")
        return 0

    report = gather(Client())
    if "--json" in sys.argv:
        print(json.dumps({**report, "needsYou": attention(report)}, indent=2))
    else:
        print(render(report))
    return 1 if attention(report) else 0


def _version(**overrides) -> dict:
    version = {
        "id": "v",
        "platform": "IOS",
        "string": "1.0.22",
        "state": "PREPARE_FOR_SUBMISSION",
        "releaseType": "AFTER_APPROVAL",
        "created": "2026-08-01T00:00:00Z",
        "build": "1022",
        "first": False,
        "listing": [
            {
                "locale": "en-GB",
                "name": "No Spoilers - Grand Prix",
                "subtitle": None,
                "privacyPolicyUrl": "https://example.invalid/privacy",
                "description": "Race week without the result.",
                # Swept, like the real listing. A "nothing is wrong here"
                # fixture that carries an owned term makes every check written
                # against it start life with an exception.
                "keywords": "motorsport,racing,schedule",
                "supportUrl": "https://example.invalid/support",
                "promotionalText": None,
                "whatsNew": "Fixes.",
                "screenshots": {"iPhone": 3, "iPad": 2},
            }
        ],
        "review": {
            "contactFirstName": "Nick",
            "contactLastName": "Pomfret",
            "contactEmail": "n@example.invalid",
            "contactPhone": "+44 7000 000000",
            "demoAccountName": "demo@example.invalid",
            "demoAccountRequired": True,
            "notes": None,
            "demoAccountPasswordSet": True,
        },
    }
    version.update(overrides)
    return version


def _distribution(platform: str = "IOS", **overrides) -> dict:
    """The ordinary state of this repo: testers on a build, several pushes behind."""
    entry = {
        "platform": platform,
        "uploaded": 9,
        "newest": "10",
        "installable": "4",
        "behind": 6,
        "searched": 7,
        "truncated": False,
    }
    entry.update(overrides)
    return entry


def _testflight(*platforms: dict, groups: list | None = None) -> dict:
    """The TestFlight section: groups once, then a walk per platform."""
    return {
        "groups": [{"name": "Internal", "internal": True, "testers": 1}]
        if groups is None
        else groups,
        "platforms": list(platforms) or [_distribution(p) for p in TESTFLIGHT_PLATFORMS],
    }


def _fixture(**overrides) -> dict:
    report = {
        "app": {
            "id": "1",
            "name": "No Spoilers - Grand Prix",
            "bundleId": BUNDLE_ID,
            "primaryLocale": "en-GB",
            "contentRights": "DOES_NOT_USE_THIRD_PARTY_CONTENT",
        },
        "categories": {"primary": "SPORTS", "secondary": None},
        "ageRating": "FOUR_PLUS",
        "versions": [_version()],
        "submissions": [
            {
                "platform": "MAC_OS",
                "state": "COMPLETE",
                "submitted": "2026-04-25",
                "items": ["APPROVED"],
            }
        ],
        "testflight": _testflight(),
    }
    report.update(overrides)
    return report


def _selftest() -> int:
    """Offline. No key, no network — signing uses a throwaway key."""
    import contextlib
    import io
    import tempfile

    failures: list[str] = []

    def expect(name: str, report: dict, fragment: str | None) -> None:
        found = attention(report)
        if fragment is None:
            if found:
                failures.append(f"{name}: expected nothing waiting, got {found}")
        elif not any(fragment in item for item in found):
            failures.append(f"{name}: nothing mentioning {fragment!r}, got {found}")

    # DER integers are signed, so both the leading-zero strip and the pad back to
    # 32 bytes have to happen. These are the two cases that break a token.
    raw = der_to_raw(bytes([0x30, 0x08, 0x02, 0x02, 0x00, 0xFF, 0x02, 0x02, 0x00, 0x01]))
    if len(raw) != 64:
        failures.append(f"der_to_raw length: {len(raw)}")
    if raw[:32] != b"\x00" * 31 + b"\xff" or raw[32:] != b"\x00" * 31 + b"\x01":
        failures.append("der_to_raw mangled r or s")
    for bad in (b"", b"\x02\x01\x00", bytes([0x30, 0x03, 0x05, 0x01, 0x00])):
        try:
            der_to_raw(bad)
            failures.append(f"der_to_raw accepted {bad!r}")
        except ValueError:
            pass
    if _b64(b"\xfb\xff") != "-_8":
        failures.append("base64url is not url-safe")

    with tempfile.TemporaryDirectory() as tmp:
        key = Path(tmp) / "t.p8"
        subprocess.run(
            ["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(key)],
            check=True,
            capture_output=True,
        )
        header, claims, signature = token("issuer", "KID", key, now=1_700_000_000).split(".")
        pad = lambda s: s + "=" * (-len(s) % 4)  # noqa: E731
        if json.loads(base64.urlsafe_b64decode(pad(header)))["kid"] != "KID":
            failures.append("kid missing from header")
        decoded = json.loads(base64.urlsafe_b64decode(pad(claims)))
        if decoded["aud"] != "appstoreconnect-v1" or decoded["exp"] - decoded["iat"] != TOKEN_LIFETIME:
            failures.append("token claims are wrong")
        if len(base64.urlsafe_b64decode(pad(signature))) != 64:
            failures.append("signature is not 64 bytes")

    # An unreadable key and an absent one need different fixes, and for as long
    # as this went through `Path.exists()` they produced the same sentence.
    with tempfile.TemporaryDirectory() as tmp:
        locked = Path(tmp) / "locked"
        locked.mkdir()
        (locked / "AuthKey_X.p8").write_bytes(b"")
        try:
            require_key(Path(tmp) / "AuthKey_X.p8", "download it")
            failures.append("require_key accepted a key that is not there")
        except SystemExit as refusal:
            if "no private key at" not in str(refusal):
                failures.append(f"absent key: {refusal}")

        locked.chmod(0o000)
        try:
            require_key(locked / "AuthKey_X.p8", "download it")
            failures.append("require_key accepted a key it cannot reach")
        except SystemExit as refusal:
            if "cannot reach the private key" not in str(refusal):
                failures.append(f"unreadable key reported as: {refusal}")
        finally:
            locked.chmod(0o700)

        readable = Path(tmp) / "AuthKey_Y.p8"
        readable.write_bytes(b"")
        if require_key(readable, "download it") != readable:
            failures.append("require_key did not return the key it was given")

    expect("everything ready", _fixture(), None)

    # A shipping app spends most of its life with nothing in preparation. That is
    # the ordinary state, and treating it as a problem would make the report
    # permanently red and therefore worthless.
    expect("on sale, nothing in flight", _fixture(versions=[_version(state="READY_FOR_SALE")]), None)
    for state in ("WAITING_FOR_REVIEW", "IN_REVIEW"):
        expect(f"{state} is Apple's turn", _fixture(versions=[_version(state=state)]), None)

    # A live version's fields are frozen and complete by definition; chasing
    # blanks in one would invent work nobody can do.
    frozen = _version(state="READY_FOR_SALE", listing=[{**_version()["listing"][0], "whatsNew": None}])
    expect("blank field on a live version", _fixture(versions=[frozen]), None)

    expect("rejected", _fixture(versions=[_version(state="REJECTED")]), "Resolution Center")
    expect(
        "approved and unreleased",
        _fixture(versions=[_version(state="PENDING_DEVELOPER_RELEASE")]),
        "waiting for you to release",
    )
    if len(attention(_fixture(versions=[_version(state="PENDING_DEVELOPER_RELEASE", build=None)]))) != 1:
        failures.append("an approved version needs no listing audit; that is one line, not five")

    expect("no build", _fixture(versions=[_version(build=None)]), "no build attached")
    for blank in (None, "", "   "):
        listing = [{**_version()["listing"][0], "description": blank}]
        expect(f"description {blank!r}", _fixture(versions=[_version(listing=listing)]), "description")
    listing = [{**_version()["listing"][0], "whatsNew": None}]
    expect("no release note", _fixture(versions=[_version(listing=listing)]), "what's new")
    listing = [{**_version()["listing"][0], "screenshots": {"iPhone": 3, "iPad": 0}}]
    expect("no iPad shots", _fixture(versions=[_version(listing=listing)]), "no iPad screenshots")

    expect("no review detail", _fixture(versions=[_version(review=None)]), "no App Review contact")
    expect(
        "no phone",
        _fixture(versions=[_version(review={**_version()["review"], "contactPhone": None})]),
        "missing phone",
    )
    expect(
        "demo account with no password",
        _fixture(versions=[_version(review={**_version()["review"], "demoAccountPasswordSet": False})]),
        "no password set",
    )
    expect(
        "unresolved submission",
        _fixture(
            submissions=[
                {
                    "platform": "IOS",
                    "state": "UNRESOLVED_ISSUES",
                    "submitted": "2026-05-15",
                    "items": ["REJECTED"],
                }
            ]
        ),
        "UNRESOLVED_ISSUES",
    )

    # The item states are the only part of a rejection the API will say, so the
    # two ways of losing them both have to be caught: reading none, and reading
    # several and printing one.
    if item_states([]) != "no items":
        failures.append(f"empty submission: {item_states([])!r}")
    if item_states(["REJECTED"]) != "REJECTED":
        failures.append(f"single item: {item_states(['REJECTED'])!r}")
    tallied = item_states(["APPROVED", "REJECTED", "APPROVED"])
    if tallied != "2 APPROVED, 1 REJECTED":
        failures.append(f"mixed items: {tallied!r}")

    # `?limit=50` on the relationship rather than `include=items` on the
    # collection: the inline list pages at ten, and a fetch that quietly
    # returned the first ten of a twelve-item submission would read as a
    # complete answer.
    asked: list[str] = []

    def _items(path: str) -> dict:
        asked.append(path)
        return {"data": [{"attributes": {"state": "APPROVED"}}, {"attributes": {"state": "REJECTED"}}]}

    if submission_items(_items, "sub-1") != ["APPROVED", "REJECTED"]:
        failures.append("submission_items dropped a state")
    if asked != ["/v1/reviewSubmissions/sub-1/items?limit=50"]:
        failures.append(f"submission_items asked for {asked}")

    # Eight cases picking the Xcode Cloud product stood here, replaying the
    # crossed products of 2026-08-12. They went with `select_ci_product` in
    # when that path was removed; the lookup they guarded has no callers now that nothing in this
    # repository talks to Xcode Cloud.

    # Screenshot families are per platform: a macOS version has desktop shots and
    # no iPhone ones, and asking it for iPhone screenshots would report a gap
    # that cannot exist.
    mac = screenshot_families("MAC_OS", [{"display": "APP_DESKTOP", "count": 4}])
    if mac != {"desktop": 4}:
        failures.append(f"macOS families: {mac}")
    ios = screenshot_families(
        "IOS",
        [
            {"display": "APP_IPHONE_65", "count": 1},
            {"display": "APP_IPAD_PRO_3GEN_129", "count": 0},
            {"display": "APP_DESKTOP", "count": 9},
        ],
    )
    if ios != {"iPhone": 1, "iPad": 0}:
        failures.append(f"iOS families: {ios}")

    # An uncountable set is unknown, never zero. `meta.paging` appears only when
    # the request includes the screenshots, so this is one forgotten query
    # parameter away from inventing a blocker.
    unknown = screenshot_families("IOS", [{"display": "APP_IPHONE_69", "count": None}])
    if unknown != {"iPhone": None, "iPad": 0}:
        failures.append(f"uncountable set: {unknown}")
    listing = [{**_version()["listing"][0], "screenshots": {"iPhone": None, "iPad": 2}}]
    expect("uncountable screenshots", _fixture(versions=[_version(listing=listing)]), None)

    # The response carries a demo account password in the clear. It must not
    # survive into the report, and least of all into `--json`.
    if "demoAccountPassword" in REVIEW_FIELDS:
        failures.append("the demo account password is being copied into the report")
    if "ap19" in json.dumps(_fixture()):
        failures.append("a password reached a fixture")

    # Ordering the builds is where this goes wrong silently. `release.sh`
    # uploads from 10000 and Xcode Cloud uses its run number, so the newest
    # build has by far the smaller number; sorting numerically would report
    # testers as up to date on whatever was last shipped by hand.
    def _build(id_: str, version: str, uploaded: str, expired: bool = False) -> dict:
        return {"id": id_, "version": version, "uploaded": uploaded, "expired": expired}

    bands = [
        _build("manual", "10001", "2026-08-01T09:00:00-07:00"),
        _build("ci", "5", "2026-08-10T01:59:08-07:00"),
    ]
    if (newest := newest_build(bands)) is None or newest["id"] != "ci":
        failures.append(f"newest_build sorted by number, not date: {newest}")
    # And the other way round, so the case above cannot pass by accident.
    if (newest := newest_build(bands[::-1])) is None or newest["id"] != "ci":
        failures.append("newest_build depends on the order the API returned")
    if [b["id"] for b in live_builds(bands)] != ["ci", "manual"]:
        failures.append("live_builds is not newest-first")

    # An expired build is never the answer, however new: it will not launch, and
    # offering it would hide the older one that still would.
    expired_newest = [
        _build("a", "3", "2026-08-01T00:00:00-07:00"),
        _build("b", "4", "2026-08-10T00:00:00-07:00", expired=True),
    ]
    if (newest := newest_build(expired_newest)) is None or newest["id"] != "a":
        failures.append(f"newest_build chose an expired build: {newest}")
    if newest_build([]) is not None:
        failures.append("newest_build invented a build from nothing")
    if newest_build([_build("a", "1", "2026-01-01T00:00:00-07:00", expired=True)]) is not None:
        failures.append("newest_build returned an expired build as the only candidate")

    # One record holds both platforms, and the newest upload is as likely to be
    # either, so every build query is filtered.
    for platform in TESTFLIGHT_PLATFORMS:
        path = builds_path("123", platform)
        if f"filter[preReleaseVersion.platform]={platform}" not in path:
            failures.append(f"builds_path lost the platform filter for {platform}")
        if "filter[app]=123" not in path:
            failures.append("builds_path lost the app filter")

    # "What's New" on a platform's first release. Apple refuses the field with a
    # 409, so asking for it is a line nobody can ever clear — and the reasoning
    # that produced it was "this app has been on sale since 1.0.13", which is
    # true of macOS and says nothing about iOS.
    blank = [{**_version()["listing"][0], "whatsNew": None}]
    expect("no release notes on an update", _fixture(versions=[_version(listing=blank)]),
           "what's new")
    if any("what's new" in item
           for item in attention(_fixture(versions=[_version(listing=blank, first=True)]))):
        failures.append("release notes were demanded for a platform's first version")

    # The owned terms. Three 4.1(a) rejections came off this app record, and the
    # macOS listing then carried `F1,Formula 1` in its keywords for nine days
    # after the sweep that was supposed to have removed them — live, unflagged,
    # and found only because someone dumped both listings side by side.
    if trademark_hits("F1,Formula 1,schedule") != ["f1", "formula 1"]:
        failures.append("trademark_hits missed the keyword list that was actually live")
    if trademark_hits("the whole Grand Prix weekend") != []:
        failures.append("trademark_hits flagged the swept wording it is meant to allow")
    # Word boundaries, both ways: a URL is worth seeing, an ordinary word is not.
    if trademark_hits("github.com/sportstimes/f1") != ["f1"]:
        failures.append("trademark_hits missed a mark inside a URL")
    for innocent in ("confirm the finish", "F10 sessions", "formulae"):
        if trademark_hits(innocent) != []:
            failures.append(f"trademark_hits matched inside a word: {innocent!r}")
    # The disclaimer has to name the marks to disclaim them, and it is matched
    # as a whole phrase so that pasting it in cannot launder the rest.
    disclaimer = "Formula 1, F1, and related marks are trademarks of Formula One Licensing BV."
    if trademark_hits(disclaimer) != []:
        failures.append("trademark_hits flagged the required trademark disclaimer")
    if trademark_hits(None) != [] or trademark_hits(42) != []:
        failures.append("trademark_hits tried to search something that is not text")

    # In the report, on the two surfaces a reviewer reads.
    marked = [{**_version()["listing"][0], "keywords": "F1,Formula 1,schedule"}]
    expect("marks in keywords", _fixture(versions=[_version(listing=marked)]), "owned terms")
    expect(
        "marks in review notes",
        _fixture(versions=[_version(review={**_version()["review"], "notes": "the F1 schedule"})]),
        "App Review notes use f1",
    )

    # A live mark with the fix staged behind it. **This case used to assert the
    # opposite** — that a pending rename silenced the report — and the store
    # then carried `No Spoilers F1` for months with nothing looking at it. The
    # listing itself is clean, so the 4.1(a) line stays quiet; what the public
    # page shows is its own line, because getting a version approved is a
    # different job from editing copy.
    staged = [{
        **_version()["listing"][0],
        "name": "No Spoilers F1",
        "pending": {"name": "No Spoilers - Grand Prix"},
    }]
    live_masked = attention(_fixture(versions=[_version(listing=staged)]))
    if any("owned terms" in item for item in live_masked):
        failures.append("a mark already fixed in the pending listing was reported as copy to edit")
    if not any("the store still shows f1" in item for item in live_masked):
        failures.append("a mark live on the store went unreported because a fix was pending")

    # The staged value keeps the mark, so there is copy to edit and that is the
    # only thing to say. Reporting it twice would make the store line noise in
    # the one case where it carries no information.
    unfixed = [{
        **_version()["listing"][0],
        "name": "No Spoilers F1",
        "pending": {"name": "No Spoilers F1 - Grand Prix"},
    }]
    live_unfixed = attention(_fixture(versions=[_version(listing=unfixed)]))
    if not any("owned terms" in item for item in live_unfixed):
        failures.append("a mark the pending name keeps was not reported as copy to edit")
    if any("the store still shows" in item for item in live_unfixed):
        failures.append("a mark the pending name keeps was reported twice")

    # `train_builds` answers the question a release asks before it builds
    # anything, and the join it depends on is the part that can silently return
    # nothing: drop the `include` and every build loses its train, every train
    # reads as empty, and every spent build number reports as free.
    def _trains(*rows: tuple[str, str, str]) -> dict:
        return {
            "data": [
                {
                    "id": build_id,
                    "attributes": {"version": number},
                    "relationships": {"preReleaseVersion": {"data": {"id": train_id}}},
                }
                for build_id, number, train_id in rows
            ],
            "included": [
                {"type": "preReleaseVersions", "id": "t1", "attributes": {"version": "1.1.2"}},
                {"type": "preReleaseVersions", "id": "t2", "attributes": {"version": "1.1.1"}},
            ],
        }

    held = train_builds(lambda _: _trains(("a", "31", "t1"), ("b", "9", "t2"), ("c", "10003", "t1")),
                        "123", "IOS")
    if held != {"1.1.2": {"31", "10003"}, "1.1.1": {"9"}}:
        failures.append(f"train_builds did not group builds by their train: {held}")

    # An app record with nothing on it yet is an empty answer, not an error.
    if train_builds(lambda _: {"data": [], "included": []}, "123", "IOS") != {}:
        failures.append("train_builds invented a train from an empty app record")

    # A build whose train did not come back is unplaceable. Guessing which
    # version owns it is how a real collision gets reported as free.
    orphan = train_builds(lambda _: {**_trains(("a", "31", "t1")), "included": []}, "123", "IOS")
    if orphan != {}:
        failures.append(f"train_builds placed a build with no train: {orphan}")

    # `closed_train` is the other half of the same question, and the half that
    # was missing when three Publish iOS runs shipped an approved 1.1.2. The
    # payload is checked again after the server's filter, so the fixture mixes
    # rows the filter should have removed.
    def _store(*rows: tuple[str, str, str]) -> dict:
        return {
            "data": [
                {
                    "id": f"v{i}",
                    "attributes": {"platform": platform, "versionString": string, "appStoreState": state},
                }
                for i, (platform, string, state) in enumerate(rows)
            ]
        }

    if closed_train(lambda _: _store(("IOS", "1.1.2", "READY_FOR_SALE")), "123", "IOS", "1.1.2") != "READY_FOR_SALE":
        failures.append("closed_train did not see an approved version as closed")
    if closed_train(lambda _: _store(("IOS", "1.1.1", "REPLACED_WITH_NEW_VERSION")), "123", "IOS", "1.1.1") != "REPLACED_WITH_NEW_VERSION":
        failures.append("closed_train reopened a version a newer one replaced")
    if closed_train(lambda _: _store(("IOS", "1.1.3", "PREPARE_FOR_SUBMISSION")), "123", "IOS", "1.1.3") is not None:
        failures.append("closed_train closed a version that is still taking builds")
    if closed_train(lambda _: _store(("IOS", "1.1.3", "WAITING_FOR_REVIEW")), "123", "IOS", "1.1.3") is not None:
        failures.append("closed_train closed a version still in review, which still takes builds")
    # Approved and not yet released: Apple already refuses uploads of it.
    for pending in ("PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE", "PROCESSING_FOR_APP_STORE"):
        if closed_train(lambda _: _store(("IOS", "1.1.3", pending)), "123", "IOS", "1.1.3") != pending:
            failures.append(f"closed_train left a {pending} version open to uploads Apple refuses")
    # And `approved_build`, asking the other question, does not count it as on the store.
    if approved_build(lambda _: _store(("IOS", "1.1.3", "PENDING_DEVELOPER_RELEASE")), "123", "IOS", "1.1.3") is not None:
        failures.append("approved_build counted an approved, unreleased version as on the store")
    if closed_train(lambda _: _store(), "123", "IOS", "1.1.3") is not None:
        failures.append("closed_train closed a version App Store Connect has never heard of")
    # Shipped on the Mac only: the iOS train of the same number is open.
    if closed_train(lambda _: _store(("MAC_OS", "1.1.2", "READY_FOR_SALE")), "123", "IOS", "1.1.2") is not None:
        failures.append("closed_train closed an iOS train because the Mac shipped that number")

    # `approved_build` reads the same record for the other fact it carries:
    # which build the users got. That is the commit `PLATFORM/vX.Y.Z` marks,
    # and the bare `v1.1.2` tag is the wrong one — it marks build 10003, the
    # first upload of a train whose approved build was 10012.
    def _store_with_builds(*rows: tuple[str, str, str, str | None]) -> dict:
        return {
            "data": [
                {
                    "id": f"v{i}",
                    "attributes": {"platform": platform, "versionString": string, "appStoreState": state},
                    "relationships": {"build": {"data": {"type": "builds", "id": f"b{i}"} if build else None}},
                }
                for i, (platform, string, state, build) in enumerate(rows)
            ],
            "included": [
                {"type": "builds", "id": f"b{i}", "attributes": {"version": build}}
                for i, (_, _, _, build) in enumerate(rows)
                if build
            ],
        }

    if approved_build(lambda _: _store_with_builds(("IOS", "1.1.2", "READY_FOR_SALE", "10012")), "123", "IOS", "1.1.2") != "10012":
        failures.append("approved_build did not name the build an approved version carries")
    current = _store_with_builds(("IOS", "1.1.2", "NOT_APPLICABLE", "10012"))
    current["data"][0]["attributes"]["appVersionState"] = "READY_FOR_DISTRIBUTION"
    if approved_build(lambda _: current, "123", "IOS", "1.1.2") != "10012":
        failures.append("approved_build ignored the current state after Ship selected it as released")
    if closed_train(lambda _: current, "123", "IOS", "1.1.2") != "READY_FOR_DISTRIBUTION":
        failures.append("closed_train ignored the current released state")
    if approved_build(lambda _: _store_with_builds(("IOS", "1.1.1", "REPLACED_WITH_NEW_VERSION", "10001")), "123", "IOS", "1.1.1") != "10001":
        failures.append("approved_build forgot the build a replaced version shipped with")
    # Submitted with a build attached, not yet on the store: nobody has it.
    if approved_build(lambda _: _store_with_builds(("IOS", "1.1.3", "WAITING_FOR_REVIEW", "10023")), "123", "IOS", "1.1.3") is not None:
        failures.append("approved_build named a build for a version still in review")
    if approved_build(lambda _: _store_with_builds(), "123", "IOS", "1.1.3") is not None:
        failures.append("approved_build invented a build for a version App Store Connect has never heard of")
    if approved_build(lambda _: _store_with_builds(("MAC_OS", "1.1.2", "READY_FOR_SALE", "10006")), "123", "IOS", "1.1.2") is not None:
        failures.append("approved_build answered for iOS with the Mac's build")
    # On the store with no build is a record this cannot reason about, and
    # "not shipped" would send the caller to tag nothing while users have it.
    try:
        approved_build(lambda _: _store_with_builds(("IOS", "1.1.2", "READY_FOR_SALE", None)), "123", "IOS", "1.1.2")
        failures.append("approved_build reported a shipped version with no build as unshipped")
    except SystemExit:
        pass

    # `highest_build` is where the build number comes from since 2026-09-05, so
    # the two ways it could undercount are the two that would be refused at
    # upload: an expired build read as freeing its number, and the other
    # platform's builds not counted at all. The low Xcode Cloud band beside
    # the 10000 band is the ordinary shape of this app's record.
    def _record(ios: list[tuple[str, bool]], mac: list[tuple[str, bool]]):
        def get(path: str) -> dict:
            rows = mac if "MAC_OS" in path else ios
            return {
                "data": [
                    {"id": f"b{number}", "attributes": {"version": number, "expired": expired, "uploadedDate": "2026-09-01T00:00:00Z"}}
                    for number, expired in rows
                ]
            }
        return get

    if highest_build(_record([("10012", False), ("99", False), ("10022", True)], [("10006", False)]), "123") != 10022:
        failures.append("highest_build did not count an expired build as holding its number")
    if highest_build(_record([("10012", False)], [("10030", False)]), "123") != 10030:
        failures.append("highest_build ignored the other platform")
    if highest_build(_record([("99", False)], []), "123") != 99:
        failures.append("highest_build could not read a record holding one platform's builds")
    for name, record in (
        ("an empty record", _record([], [])),
        ("a build number that is not a number", _record([("1.2", False)], [])),
    ):
        try:
            highest_build(record, "123")
            failures.append(f"highest_build answered for {name}")
        except SystemExit:
            pass

    # `next_build` faces what `Ship iOS` #20 met: a read that times out before
    # any number is reserved. Each case scripts the answers to successive reads.
    def _flaky(*answers: object):
        record = _record([("10012", False)], [("10030", False)])
        queue = list(answers)
        asked: list[str] = []

        def get(path: str) -> dict:
            asked.append(path)
            answer = queue.pop(0) if queue else None
            if isinstance(answer, BaseException):
                raise answer
            return {"data": [{"id": "123", "attributes": {"bundleId": BUNDLE_ID}}]} if path.startswith("/v1/apps?") else record(path)

        return get, asked

    slept: list[float] = []
    for name, failure in (
        ("a timed-out read", TimeoutError("The read operation timed out")),
        ("a 503", Refused("GET", "/v1/apps", 503, "Service Unavailable")),
        ("a 429", Refused("GET", "/v1/apps", 429, "Too Many Requests")),
    ):
        slept.clear()
        retried, _ = _flaky(failure)
        with contextlib.redirect_stderr(io.StringIO()) as said:
            answer = next_build(retried, slept.append, lambda: 0.0)
        if answer != 10031 or slept != [5.0]:
            failures.append(f"next_build did not ride out {name}: {answer}, pauses {slept}")
        if "asking again" not in said.getvalue():
            failures.append(f"next_build asked again after {name} without saying so")

    slept.clear()
    timed_out = TimeoutError("The read operation timed out")
    silent, asked = _flaky(timed_out, timed_out, timed_out, timed_out)
    with contextlib.redirect_stderr(io.StringIO()):
        try:
            next_build(silent, slept.append, lambda: 0.0)
            failures.append("next_build answered when every attempt timed out")
        except Refused:
            failures.append("next_build dressed a timeout up as an HTTP refusal")
        except SystemExit as stopped:
            for fragment in ("after 3 attempts", "timed out", "no build number was chosen"):
                if fragment not in str(stopped):
                    failures.append(f"next_build's last word does not say {fragment!r}: {stopped}")
    if len(asked) != 3 or slept != [5.0, 10.0]:
        failures.append(f"next_build asked {len(asked)} times with pauses {slept}, not 3 with 5 then 10")

    forbidden, asked = _flaky(Refused("GET", "/v1/apps", 403, "Forbidden"))
    try:
        next_build(forbidden, slept.append, lambda: 0.0)
        failures.append("next_build answered through a 403")
    except Refused as stopped:
        if stopped.status != 403 or len(asked) != 1:
            failures.append(f"next_build asked {len(asked)} times through a 403, which will not change")

    # The deadline, on a clock each read moves on by a hundred seconds: one
    # case gives up rather than pause past it, the other starts no read past it.
    def _slow(failure: BaseException | None):
        now = [0.0]
        answers, _ = _flaky()
        reads: list[str] = []

        def get(path: str) -> dict:
            reads.append(path)
            now[0] += 100.0
            if failure is not None:
                raise failure
            return answers(path)

        def sleep(seconds: float) -> None:
            now[0] += seconds

        return get, sleep, (lambda: now[0]), reads

    for name, failure, pieces in (
        ("stop asking when the next pause passes the deadline", timed_out, ("after 2 attempts in 205 seconds",)),
        ("start no read past the deadline", None, ("after 1 attempts in 200 seconds", "180-second deadline passed")),
    ):
        get, sleep, clock, reads = _slow(failure)
        with contextlib.redirect_stderr(io.StringIO()):
            try:
                next_build(get, sleep, clock)
                failures.append(f"next_build did not {name}: it answered")
            except SystemExit as stopped:
                for fragment in pieces:
                    if fragment not in str(stopped):
                        failures.append(f"next_build did not {name}: {stopped}")
        if len(reads) != 2:
            failures.append(f"next_build did not {name}: {len(reads)} reads")

    # Paging. The first page used to be read as the whole collection, which is
    # an undercount the moment a platform holds more than one page of builds —
    # and an undercounted `highest_build` is a number Apple refuses after the
    # archive. Two pages, the second holding the highest number, is that case.
    def _paged(path: str) -> dict:
        second = "cursor=two" in path
        rows = [("10030", False)] if second else [("10012", False), ("99", True)]
        return {
            "data": [
                {"id": f"b{number}", "attributes": {"version": number, "expired": expired, "uploadedDate": "2026-09-01T00:00:00Z"}}
                for number, expired in rows
            ],
            "included": [{"type": "preReleaseVersions", "id": "t2" if second else "t1"}],
            "links": {} if second else {"next": f"{API}{path}&cursor=two"},
        }

    walked_pages = all_pages(_paged, "/v1/builds?limit=2")
    if [row["id"] for row in walked_pages["data"]] != ["b10012", "b99", "b10030"]:
        failures.append(f"all_pages did not gather every page's data in order: {walked_pages['data']}")
    if [row["id"] for row in walked_pages["included"]] != ["t1", "t2"]:
        failures.append("all_pages dropped a later page's included resources")
    if highest_build(lambda path: _paged(path) if "IOS" in path else {"data": []}, "123") != 10030:
        failures.append("highest_build did not count a build on the second page")
    # A cursor that never ends, and one that leads off the API, are both
    # refused rather than answered with whatever had arrived.
    try:
        all_pages(lambda _: {"data": [{"id": "x"}] * 1000, "links": {"next": f"{API}/v1/builds?cursor=again"}}, "/v1/builds")
        failures.append("all_pages returned a partial answer from a cursor that never ends")
    except SystemExit:
        pass
    try:
        all_pages(lambda _: {"data": [], "links": {"next": "https://example.invalid/v1/builds"}}, "/v1/builds")
        failures.append("all_pages followed a next link away from the API")
    except SystemExit:
        pass

    # argparse exits 2 on a usage error of its own, so the spent answer cannot
    # also be 2 — a mistyped flag would reach a release script wearing the
    # answer "that build number is taken".
    if SPENT_EXIT in (0, 1, 2):
        failures.append(f"SPENT_EXIT {SPENT_EXIT} collides with an exit code that means something else")

    # The report covers macOS because Xcode Cloud archives it. Losing that is
    # losing the whole point of this section: a stranded Mac build reads as no
    # Mac build, and every other signal reads as success.
    if "MAC_OS" not in TESTFLIGHT_PLATFORMS:
        failures.append("the report stopped covering macOS")
    if platform_flag("MAC_OS") != "macos" or platform_flag("IOS") != "ios":
        failures.append("the --platform flag named for a platform would not deliver to it")
    try:
        stray = platform_flag("TVOS")
        failures.append(f"platform_flag invented a flag for an uncovered platform: {stray}")
    except SystemExit:
        pass

    # The phrase is the whole point of the section, so its four shapes are
    # pinned. Singular and plural because "1 builds behind" is the kind of thing
    # that makes a report look unmaintained.
    if installable_phrase(_distribution(installable="10", behind=0)) != "build 10 — the newest":
        failures.append("a fully delivered build is not reported as the newest")
    if "1 build behind" not in installable_phrase(_distribution(installable="9", behind=1)):
        failures.append("one build behind is not singular")
    if "6 builds behind build 10" not in installable_phrase(_distribution()):
        failures.append("the behind-count does not name both builds")
    for name, entry in (
        (
            "no builds at all",
            _distribution(uploaded=0, newest=None, installable=None, behind=None, searched=0),
        ),
        ("walk truncated", _distribution(installable=None, behind=None, searched=10, truncated=True)),
        ("nothing delivered", _distribution(installable=None, behind=None, searched=3)),
    ):
        if not installable_phrase(entry).startswith("nothing"):
            failures.append(f"{name}: 'nothing' was not said plainly")

    # The distinction that matters at the level of the printed line:
    # a Mac build nobody handed over, against no Mac build at all. Both are
    # "testers can install nothing" and they need entirely different work.
    stranded = installable_phrase(_distribution("MAC_OS", installable=None, behind=None, searched=4))
    absent = installable_phrase(
        _distribution("MAC_OS", uploaded=0, newest=None, installable=None, behind=None, searched=0)
    )
    if stranded == absent:
        failures.append("a stranded build and a platform with no builds print identically")
    if "no build exists" not in absent:
        failures.append(f"a platform with no builds does not say so: {absent!r}")
    if "expired" not in installable_phrase(
        _distribution("MAC_OS", newest=None, installable=None, behind=None, searched=0)
    ):
        failures.append("an all-expired platform was reported as having no builds")

    # The trap this section was designed around: with delivery a manual command
    # the testers are behind after every push, and a warning that is always on
    # is the same as no warning. Being behind must stay silent — on both
    # platforms, since a naive port would have doubled the false alarm.
    expect("testers behind but installing", _fixture(), None)
    expect(
        "behind on both platforms",
        _fixture(testflight=_testflight(_distribution("IOS"), _distribution("MAC_OS"))),
        None,
    )
    expect(
        "nothing in any group",
        _fixture(
            testflight=_testflight(_distribution(installable=None, behind=None, searched=7))
        ),
        "can install nothing",
    )

    # A walk that ran out is not a platform with nothing delivered. Measured on
    # 2026-08-17: the macOS build a group held was the eleventh, one past a
    # ten-build walk, and claiming "testers can install nothing" there is a
    # false statement about a platform that was merely behind.
    ran_out = _fixture(
        testflight=_testflight(
            _distribution(
                "MAC_OS", installable=None, behind=None, searched=20, truncated=True
            )
        )
    )
    expect("walk truncated is not a failure", ran_out, None)
    if "none of the newest" not in installable_phrase(ran_out["testflight"]["platforms"][0]):
        failures.append("a truncated walk did not say the search ran out")

    # The whole point of the task: iOS delivered, Mac stranded. The report has
    # to name macOS, and it has to name the command that fixes macOS rather than
    # the one that fixes iOS.
    mac_stranded = _fixture(
        testflight=_testflight(
            _distribution("IOS"),
            _distribution("MAC_OS", installable=None, behind=None, searched=4),
        )
    )
    expect("mac stranded, ios fine", mac_stranded, "no MAC_OS build is in a tester group")
    if not any("--platform macos" in item for item in attention(mac_stranded)):
        failures.append("a stranded Mac build was answered with the iOS delivery command")
    if any("IOS build is in a tester group" in item for item in attention(mac_stranded)):
        failures.append("a healthy iOS platform was reported alongside the stranded Mac one")

    # And a Mac platform with nothing on it is a different sentence again.
    no_mac = _fixture(
        testflight=_testflight(
            _distribution("IOS"),
            _distribution("MAC_OS", uploaded=0, newest=None, installable=None, behind=None, searched=0),
        )
    )
    expect("no mac build at all", no_mac, "holds no MAC_OS build at all")
    if any("expired" in item for item in attention(no_mac)):
        failures.append("a platform with no builds was reported as one whose builds expired")

    # The groups are app-wide, so their two failures are said once however many
    # platforms are covered — twice would read as two separate audiences.
    empty_groups = _fixture(testflight=_testflight(groups=[]))
    expect("no groups exist", empty_groups, "no TestFlight group")
    if len([i for i in attention(empty_groups) if "TestFlight group" in i]) != 1:
        failures.append("the missing-group warning was printed once per platform")
    expect(
        "group with no testers",
        _fixture(
            testflight=_testflight(groups=[{"name": "Internal", "internal": True, "testers": 0}])
        ),
        "reach nobody",
    )
    # Everything expired says so, rather than blaming the delivery command for a
    # hand-over that would not help.
    gone = _fixture(
        testflight=_testflight(
            _distribution(newest=None, installable=None, behind=None, searched=0)
        )
    )
    expect("every build expired", gone, "expired")
    if any("can install nothing" in item for item in attention(gone)):
        failures.append("an all-expired app was reported as an undelivered one")

    # Groups are fetched by `tester_groups` and by nothing else. The walk asking
    # for them again is what would print one audience twice, and it is invisible
    # in the output until somebody counts the requests.
    asked: list[str] = []

    def _walk(path: str) -> dict:
        asked.append(path)
        if "/betaGroups" in path:
            return {"data": []}
        if path.startswith("/v1/builds?"):
            return {
                "data": [
                    {
                        "id": "b1",
                        "attributes": {
                            "version": "15",
                            "expired": False,
                            "uploadedDate": "2026-08-14T00:00:00-07:00",
                        },
                    }
                ]
            }
        return {"included": [{"id": "g1"}]}

    walked = distribution(_walk, "app-1", "MAC_OS")
    if any("betaGroups?limit" in path or "/betaTesters" in path for path in asked):
        failures.append(f"distribution fetched the tester groups itself: {asked}")
    if walked["platform"] != "MAC_OS" or walked["installable"] != "15":
        failures.append(f"distribution did not walk the platform it was given: {walked}")
    if not any("filter[preReleaseVersion.platform]=MAC_OS" in path for path in asked):
        failures.append("distribution asked for builds without the platform filter")

    rendered = render(_fixture())
    for fragment in (
        "APP INFORMATION",
        "IOS  1.0.22",
        "TESTFLIGHT",
        "6 builds behind build 10",
        "NOT VISIBLE HERE",
        "Resolution Center only",
        "COMPLETE             2026-04-25  APPROVED",
    ):
        if fragment not in rendered:
            failures.append(f"render dropped {fragment!r}")

    # Both platforms appear, and the tester group appears once above them.
    for platform in TESTFLIGHT_PLATFORMS:
        if f"\n  {platform}\n" not in rendered:
            failures.append(f"render dropped the {platform} block")
    if rendered.count("tester group") != 1:
        failures.append("the tester group was printed once per platform")
    if rendered.count("testers can install") != len(TESTFLIGHT_PLATFORMS):
        failures.append("a platform was rendered without its installable line")
    if "!" in rendered:
        failures.append("a ready fixture should render nothing under NEEDS YOU")
    if "password set" not in rendered or "ap19" in rendered:
        failures.append("the demo account should render as set, never as a value")

    # An app-wide rename waiting on this version is named rather than hidden behind the
    # live value. Reporting only what the store says today made a rename that had already
    # shipped look like it had never been made — and the rename was what a rejection had
    # asked for, so the report agreed with the rejection against the fix.
    pending = _fixture()
    pending["versions"][0]["listing"][0]["pending"] = {"name": "No Spoilers - GP"}
    pending_rendered = render(pending)
    if "pending, ships with this version" not in pending_rendered:
        failures.append("a pending app-wide edit was not reported")
    if "No Spoilers - GP" not in pending_rendered:
        failures.append("the pending value itself was not shown")
    if "No Spoilers - Grand Prix" not in pending_rendered:
        failures.append("the live value should stay the headline")
    if "pending" in rendered:
        failures.append("a listing with no pending edit should not mention one")

    # An HTTP error from a read carries its status, so a caller can tell Apple being briefly
    # unavailable from Apple saying no. Until 2026-09-10 only the writer's did, and
    # `submit_build.py`'s wait, which retries a 503, asked once and stopped.
    opened = urllib.request.urlopen
    reader = Client.__new__(Client)
    reader.bearer = "selftest"

    def unavailable(request, timeout):
        raise urllib.error.HTTPError(request.full_url, 503, "Service Unavailable", None, io.BytesIO(b"busy"))

    try:
        urllib.request.urlopen = unavailable
        reader.get("/v1/builds")
        failures.append("a read answered with HTTP 503 returned instead of refusing")
    except SystemExit as error:
        if not isinstance(error, Refused) or error.status != 503:
            failures.append(f"a read's HTTP 503 was raised without its status: {error!r}")
    finally:
        urllib.request.urlopen = opened

    for failure in failures:
        print(f"  FAIL {failure}", file=sys.stderr)
    print(f"appstore_status selftest: 129 cases, {len(failures)} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(_selftest())
    sys.exit(main())
