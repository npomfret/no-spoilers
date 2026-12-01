# Shared Apple Ship version policy

The recent Ship repair delivered 1.1.8 from committed 1.1.7 (TeamCity iOS 6593
and macOS 6598 at 59b9b34). Its exact-patch probing can still select below a
newer approved minor/major release. Replace it with agent-standards' canonical
sync-delivered `scripts/apple_ship_version.py`, reading every platform-specific
store-history page through the existing `appstore_status.all_pages` client.

Both Ship configurations keep their existing exact verified SHA, reservation,
approval tags, signing and distribution operations. Selected versions are
archive settings, never branch commits. The shared apple-shipping skill owns
the fleet pattern. Existing source declarations and untracked Xcode Cloud files
are outside this tooling change.

The submit_build and appstore_status offline selftests pass. Archive fixtures
now reject incorrect app IDs and missing/stale widgets through the shared exact
identity/stamp validator, preserving artifact paths. The current Apple state
field is normalized consistently for selection and approval tags; approval
recording shares its existing bounded phase. Canonical policy, projection and
catalogue checks passed 46 serial cases in agent-standards. Independent source
and generated-delivery review is clean. Implementation 6bd2707 is on main and
pushed. Machine bootstrap succeeded; native Codex discovered the skill and
trusted unchanged hook commands. A cold Claude session successfully invoked
`apple-shipping:apple-shipping` and returned the committed-floor rule, using
only the Skill tool. Final sync check passes. No new build was uploaded.
