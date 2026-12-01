"""Shared Apple Ship marketing-version policy, delivered by agent-standards sync.

Callers supply complete App Store version history using their existing paged
client. No credentials, I/O, source edits or release orchestration live here.
"""
from __future__ import annotations

from collections.abc import Iterable, Mapping
import re


# appStoreState (legacy) and appVersionState (current). Both describe the same
# approved train boundary. Apple documents these in AppStoreVersionState and
# AppVersionState; do not confuse them with TestFlight processing states.
CLOSED_STATES = frozenset({
    "READY_FOR_SALE", "READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION",
    "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE", "PENDING_DEVELOPER_RELEASE",
    "PENDING_APPLE_RELEASE", "PROCESSING_FOR_APP_STORE", "PROCESSING_FOR_DISTRIBUTION",
    "PENDING_CONTRACT", "PREORDER_READY_FOR_SALE", "ACCEPTED",
})
OPEN_STATES = frozenset({
    "PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "IN_REVIEW",
    "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY",
    "WAITING_FOR_EXPORT_COMPLIANCE",
})


def version_parts(version: str) -> tuple[int, int, int]:
    """Compare existing two-component versions numerically as X.Y.0."""
    if not isinstance(version, str) or not re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", version):
        raise ValueError(f"invalid Apple marketing version: {version!r}")
    parts = [int(part) for part in version.split(".")]
    return parts[0], parts[1], parts[2] if len(parts) == 3 else 0


def shipping_version(
    committed: str, platform: str, versions: Iterable[Mapping],
) -> tuple[str, list[tuple[str, str]]]:
    """Choose above every closed train on this platform, preserving a newer floor.

    Return the chosen version and the closed records at/above the committed
    floor, in numeric order, for callers that record approval provenance.
    A missing platform/state or unknown state cannot establish an open train.
    """
    floor = version_parts(committed)
    if platform not in {"IOS", "MAC_OS", "TV_OS", "VISION_OS"}:
        raise ValueError(f"unsupported Apple store platform: {platform!r}")
    closed = {}
    for record in versions:
        attributes = record["attributes"]
        reported_platform = attributes["platform"]
        if reported_platform != platform:
            if not reported_platform:
                raise ValueError("App Store version has no platform")
            continue
        version = attributes["versionString"]
        parts = version_parts(version)
        state = attributes.get("appVersionState") or attributes.get("appStoreState")
        if state not in CLOSED_STATES | OPEN_STATES:
            raise ValueError(f"unknown App Store version state for {platform} {version}: {state!r}")
        if state in CLOSED_STATES:
            closed[parts] = (version, state)
    passed = [closed[parts] for parts in sorted(closed) if parts >= floor]
    if not passed:
        return committed, []
    major, minor, patch = max(closed)
    return f"{major}.{minor}.{patch + 1}", passed


def archive_bundle_problems(bundles: Mapping[str, Mapping], version: str, number: int, expected_identifiers: Iterable[str]) -> list[str]:
    """Check exact bundle identities and resolved stamps; labels preserve artifact paths."""
    expected = frozenset(expected_identifiers)
    if len(bundles) != len(expected):
        return [f"the archive holds {len(bundles)} bundle(s), not the expected {len(expected)}"]
    actual = {info.get("CFBundleIdentifier") for info in bundles.values()}
    if actual != expected:
        found = [(label, info.get("CFBundleIdentifier")) for label, info in bundles.items()]
        return [f"archive bundle identifiers {found!r} differ from {sorted(expected)!r}"]
    problems = []
    for label, info in bundles.items():
        for key, wanted in (("CFBundleShortVersionString", version), ("CFBundleVersion", str(number))):
            if info.get(key) != wanted:
                problems.append(f"{label} reads {key} {info.get(key)!r}, not {wanted!r}")
    return problems
