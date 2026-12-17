# Move the two existing manual TeamCity Ship configurations

Reuse scripts/ci-publish.sh, the green Verify revision, full history,
the 210 minute bound and the TeamCity evidence paths on both platforms.
Keep checks read-only by default. Require a person for delivery and keep
the TeamCity fallback until the first approved Jenkins upload.

Seven offline selftest scripts passed. Shared Groovy simulation verified
both platform commands and refused missing verification evidence, changed
settings, failed builds and cancellation. Independent review cleared
the settings check. Live checks require the updated controller and a
fresh Verify. No archive, upload or distribution was requested.

## Jenkins cutover, 17 December

Pause all 6 TeamCity configurations, preserving their IDs and history.
Jenkins owns verification. Keep delivery manual and require owner approval
before the first upload. Verify the imported pause state on TeamCity.
