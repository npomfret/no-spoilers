# Shipping No Spoilers

The [release workflow](../.claude/skills/release-and-delivery/SKILL.md)
owns platform, build, approval and distribution choices. Follow its
[build instructions](guides/building.md). Inspect TeamCity with
`python3 scripts/teamcity.py status` and check the intended revision.

- For an authorised TestFlight upload a person presses Run in TeamCity
  for [Ship iOS or Ship macOS](../.teamcity/settings.kts). Do not trigger
  either job via the CLI or API. Verify is a
  prerequisite. Confirm the reserved build number and platform in
  App Store Connect.
- If distribution failed after upload, retain the [job evidence](troubleshooting.md)
  and follow the release workflow's recovery step for that existing build.
  Do not upload a second build to retry distribution.

## Jenkins handover

The existing Jenkins ios-readiness and macos-readiness jobs map to the two
Ship configurations. Check the deployed job definition before handover.
The default check contacts Apple without reserving or uploading a build.
Each mode requires the full SHA of a successful Verify or Verify commit
on main. Archive-only exports locally. Delivery requires a separate
interactive confirmation of the platform job and SHA. Keep delivery on
TeamCity until the owner approves the first Jenkins upload per platform.
Never run both providers for one release.
