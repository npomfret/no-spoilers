---
name: release-and-delivery
description: Use when the task involves inspecting or changing App Review, App Store Connect, TestFlight, Jenkins publishing, release delivery, or listing screenshots. Preserves remote read/write boundaries. Do not infer release intent from a successful build or completed feature.
user-invocable: true
---

# Release And Delivery

## Required flow

1. Read the relevant section of `docs/guides/building.md`, the owning script's docstring, and the
   active release task before running a delivery command. Use `docs/guides/important-code.md` only
   when ownership is unclear.
2. Inspect the working tree, current branch, and the actual wrapper or Python script. Do not infer a release path from an old task or command history.
3. Classify the requested action before proceeding:
   - read-only status: `scripts/appstore_status.py`
   - App Review conversation or reply: from sibling repo `../apple-appstoreconnect-api`, run
     `node dist/cli.js report 6761343835`; never read its `tmp/curl.txt`
   - TestFlight delivery: Jenkins' `Ship iOS` and `Ship macOS`, manual only and pressed by a
     person, which run `scripts/submit_build.py` behind `scripts/ci-publish.sh`, one platform per
     run. It reserves a `build/N` tag before archiving, delivers that exact build, and never
     commits, rebases or pushes a branch. Do not run `submit_build.py --apply` locally: every build
     goes through Jenkins after owner approval. Follow `docs/deployment.md`
   - Handing an uploaded build to testers, or recovering a delivery `Ship` could not finish:
     `scripts/testflight_distribute.py --platform <p> --build N --apply`, with N from the run's record
   - App Store listing copy or version metadata: edit `listing/<platform>/*.txt`, then `scripts/appstore_listing.py --platform <p> --apply`
   - Moving the committed marketing version (a deliberate jump such as 1.2.0): `scripts/open-version.sh X.Y.Z`,
     which commits and pushes `open vX.Y.Z`. `Ship` steps past a released version by itself
     (`scripts/apple_ship_version.py: shipping_version`, shared `apple-shipping` skill),
     stamping above the highest approved platform version without a commit
   - Recording an approval: `scripts/tag_approved.py PLATFORM VERSION --apply` writes
     `ios/vX.Y.Z` or `macos/vX.Y.Z` on the approved build's commit, run by a person for either
     platform once Apple approves. Never move a version tag by hand; historical bare `vX.Y.Z`
     tags are retained as release provenance
   - deterministic listing screenshots: `scripts/screenshots.py` (iOS, simulator) or `scripts/mac_screenshots.py` (macOS, the real app on this machine)
4. Treat every action other than the two status scripts and screenshot dry runs as an external write. Work out the exact platform, channel, version and tester group from the task and the repo, and state them in your report.
5. Preserve existing boundaries: `appstore_status.py` remains read-only;
   `testflight_distribute.py` owns TestFlight metadata and groups; `appstore_listing.py` owns listing
   copy and build attachment; `appstore_screenshots.py` owns listing images; `tag_approved.py` owns
   the approval tags and writes only to git; the sibling bot owns Resolution Center conversation.
   Never edit listing copy in the App Store Connect web form.
6. Never submit anything for App Review. No tool here does it and none should: it is a person pressing Submit.
7. For screenshots, use only the project-owned simulator names in `docs/guides/building.md`. A new
   simulator must launch the app once to register WidgetKit before capture; after that launch, the
   capture script re-seeds the fixture. Do not launch the app between seeding and capture.
8. Report the exact command, external effect, and any manual follow-up. Never claim store or TestFlight delivery from a green local build alone.

## Do not

- Do not introduce a second release engine or put credentials into the verification jobs.
- Do not guess credentials, App Store Connect IDs, build numbers, groups, or release channels.
- Do not treat the highest build number as the newest upload.
