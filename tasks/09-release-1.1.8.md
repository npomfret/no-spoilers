# Prepare 1.1.8 for the App Store

Prepare the iOS and macOS release drafts with release-specific notes and uploaded
1.1.8 builds. Stop before App Review submission.

## Scope and decisions

- App 6761343835; IOS and MAC_OS; locale en-GB. Inventory: the two maintained
  `listing/{ios,macos}/whats-new.txt` files, both version records and build relationships.
- 1.1.7 is now READY_FOR_SALE on both platforms: iOS 10068, macOS 10069. This
  supersedes the previous preparation task and its provisional iOS replacement item;
  that change is included in the new release instead.
- Prepare 1.1.8 with iOS 10071 and macOS 10070. Both are VALID, unexpired and
  APP_STORE_ELIGIBLE, uploaded on 2026-12-01. Both prerelease versions are 1.1.8.
  Remote annotated build tags resolve to source `59b9b34ff10259b3996d4bc8280539c48b8a4111`.
- Use the requested sibling `apple-appstoreconnect-api` client and supplied capture
  for Resolution Center and App Privacy reads. Confirmed its resolved capture path is
  `/Users/nickpomfret/projects/apple-appstoreconnect-api/tmp/curl.txt`; no capture
  contents were displayed. Its current metadata capability does not prepare versions.
  Reuse `scripts/appstore_listing.py` for official metadata/build writes, as required
  by the project release workflow; no new release mechanism or private write.
- Preserve screenshots, review contacts, other listing copy and release policy.
  No archive, upload, TestFlight group change, version-floor bump or review submission.
- Release copy describes source changes since the released builds: finish confirmation,
  iOS page dots/timing separators and macOS weekend navigation. Background refresh
  remains subject to iOS scheduling.

## Acceptance and evidence

- [x] Read current remote versions, build identities, processing and eligibility.
- [x] Supplied browser session reads succeeded: only historical 1.1.2 review thread;
  App Privacy published, DATA_NOT_COLLECTED, no additional declarations.
- [x] Independent release-copy and spoiler-safety review: no substantive findings.
  Checked source files match the uploaded revision (empty diff from 59b9b34 to HEAD).
- [x] Listing script selftest: 15 cases, zero failures; no concurrent test run.
- [x] Listing script dry runs: each would create 1.1.8; no existing draft.
- [x] Create 1.1.8 records, write maintained copy and attach explicit builds.
- [x] Read back copy, relationships, screenshots, contacts and preparation state.

Both records are PREPARE_FOR_SUBMISSION, release type AFTER_APPROVAL, with their
explicit builds attached. Review contacts are complete and no demo account is required.
Inherited screenshots: three iPhone, three iPad, two desktop. Counts were checked;
images were not replaced or visually re-reviewed. The final status report has no
attention items. Evidence: `tmp/logs/release-1.1.8-status-after.json`.

Local evidence: `tmp/logs/release-status-current.json`,
`tmp/logs/release-candidate-builds.json`, `tmp/logs/release-privacy-current.json`.
Review responses and request logs are retained under `tmp/logs/release-review-current*`.
Only safe bounded summaries should be displayed; attachment URLs are credentials.

No app code changed. App builds and full core tests are outside this metadata-only task.
App Review submission remains a person's manual action.

## Applied commands

```
python3 scripts/appstore_listing.py --platform ios --version 1.1.8 --create --build 10071 --apply
python3 scripts/appstore_listing.py --platform macos --version 1.1.8 --create --build 10070 --apply
```

Both succeeded. Existing keywords, description, promotional text and review notes were
already correct. Only What's New changed; explicit builds were attached. Repeating the
commands without `--create` and `--apply` confirms the copy and attached builds match.
Evidence: `tmp/logs/release-1.1.8-{ios,macos}-{preview,apply,readback}.log`.
