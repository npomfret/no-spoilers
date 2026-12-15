# Shipping No Spoilers

The [release workflow](../.claude/skills/release-and-delivery/SKILL.md)
owns platform, build, approval and distribution choices. Follow its
[build instructions](guides/building.md). Inspect TeamCity with
`python3 scripts/teamcity.py status` and check the intended revision.

- For an authorised TestFlight upload a person starts the manual
  [ShipIos or ShipMacos job](../.teamcity/settings.kts). Verify is a
  prerequisite. Confirm the reserved build number and platform in
  App Store Connect.
- If distribution failed after upload, retain the [job evidence](troubleshooting.md)
  and follow the release workflow's recovery step for that existing build.
  Do not upload a second build to retry distribution.
