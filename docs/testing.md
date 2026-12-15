# Testing

Use the [testing guide](guides/testing.md) for core tests and widget evidence.
Pair native changes with the relevant [build wrapper](guides/building.md).
For Python helpers run `scripts/verify-python-selftests.sh`.
[Jenkins](../Jenkinsfile) verifies unsigned builds, Swift tests and Python
self-tests. Use [CI evidence](troubleshooting.md) for the matching revision.
The manual shipping chains still depend on [TeamCity Verify](../.teamcity/settings.kts).
