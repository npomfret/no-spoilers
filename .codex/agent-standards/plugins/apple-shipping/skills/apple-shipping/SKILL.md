---
name: apple-shipping
description: Configure, repair or operate Apple Ship builds and TestFlight delivery, including marketing versions, closed release trains, exact verified revisions, archive stamps and recovery. Not for ordinary simulator builds or App Store listing edits.
---

Check the project's release and build instructions and read `docs/deployment.md`
where present. Confirm which platforms have a TestFlight workflow, its trigger,
verification dependency and recovery procedure. A local install, simulator
build or verification job alone establishes no upload path. If the requested
workflow is absent, report that and apply this policy when adding one.
Check who may start Ship. For a human-only step, describe the manual action
and do not suggest an API or CLI trigger. Use the project's existing entry
point and API client for automated steps. A request to repair Ship does
not request an upload or App Review submission. Preserve the project's chosen
manual/automatic cadence, signing profiles, tester audiences and approval tags.
Do not introduce GitHub Actions or a second delivery engine.

### Source and version

Ship an exact successful verification revision. A snapshot chain must pin that
SHA; a job that selects an earlier successful verification must check its ID,
revision and settings identity and archive an isolated checkout of that SHA.
Never commit, pull, rebase or advance a branch inside Ship. A `--tested` shortcut
is valid only when that exact revision has passed the required gates.

The committed marketing version is a floor. Use the shared
`scripts/apple_ship_version.py:shipping_version`, delivered by `sync.py` to
projects with a managed Ship pipeline. Supply the complete App Store version history through the
project's existing paginated client. Scope by platform and verify the returned
platform too. Approved-but-unreleased trains are closed, as are released,
replaced and removed versions. Unknown or incomplete state is an error.

Keep a committed version above every closed version. Otherwise use the patch
after the highest closed version, compared numerically. Do not probe only
successive exact patch records: committed 1.1.7 plus approved 1.2.0 must select
1.2.1 even when 1.1.8 has no record. An open train can receive repeated builds;
do not bump the marketing version on every upload. A deliberate larger version
change belongs in the project before verification.

Stamp the chosen `MARKETING_VERSION` and allocated `CURRENT_PROJECT_VERSION`
on the archive command, reaching the app and every extension without editing
source. Check the archived bundle identities and both versions before upload.
Set `manageAppVersionAndBuildNumber=false` during export so Xcode preserves the
chosen identity. Keep the project's established build-number ledger and
serialization; include expired builds and every API page, plus reservations
where the project uses them. Never reset the ledger during migration.
For macOS, the build number must increase across marketing versions: an empty
new train does not permit restarting at 1. See Apple's
[version/build-number rules](https://developer.apple.com/library/archive/technotes/tn2420/_index.html).

### Upload and recovery

Upload once, wait for processing within explicit bounds, then hand that exact
platform/version/build or ASC build ID to the existing distribution operation.
Confirm the tester note and intended group membership. An accepted upload alone
does not mean delivery succeeded. App Review remains a separate manual action;
preserve any explicitly configured external TestFlight beta-review policy.

Record source SHA, committed/chosen versions, platform, build identity and each
completed phase. Retain the record and safe export diagnostics on failure.
Recovery delivers the recorded build and its recorded version, even after a
later version is approved; it must not select a new version or upload again.
Keep each phase bounded inside the CI job's limit with room to save evidence.
Do not raise a limit without the measured evidence required by test-design.

### Verification

Run offline policy/adapter regressions serially: open and closed trains,
approved-but-unreleased states, numeric ordering, skipped minor/major versions,
platform independence, complete pagination, archive stamps and recorded-build
recovery. Verify the generated helper and skill through `sync.py build`,
`check`, `apply` and machine bootstrap. A live delivery is evidence only when
its record confirms the exact build reached its intended testers.

These guarantees follow Apple's documented
[upload identity](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds)
and the CI providers' provenance mechanisms documented in the shared Apple
delivery reference below.
A source snapshot synchronizes revisions; transferring a previously built
artifact additionally needs an artifact dependency. Archive a device Release
once, then upload/distribute that archive; do not rebuild during recovery.

Apple's state definitions: [AppStoreVersionState](https://developer.apple.com/documentation/appstoreconnectapi/appstoreversionstate)
and [AppVersionState](https://developer.apple.com/documentation/appstoreconnectapi/appversionstate).
For signing and export evidence, read
`~/projects/agent-standards/docs/apple-testflight-delivery.md`.

*Generated from `npomfret/agent-standards`. Edit the standard there, not this copy.*
