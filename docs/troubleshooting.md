# Troubleshooting No Spoilers

## Stale widgets, missing finish confirmations or app errors

Start with the [device and archive guide](guides/troubleshooting.md). Select the
affected Mac, simulator, iPhone or log archive. Compare each process’s launch
and refresh times in the same collection before diagnosing a stale widget.
Use the decoded audit events to avoid exposing race results.

## Unsigned Jenkins checks

Match the revision in `no-spoilers/verify-commit` for an exact SHA, or
`no-spoilers/verify` for tracked main builds. Follow the failed
[Jenkins leg](../Jenkinsfile) to its own job and build number. In the
`snowmonkey-proxy-common` checkout with controller SSH access, replace JOB
and N in `python3 scripts/jenkins-pilot.py --config jenkins-pilot/config.json logs --job no-spoilers/JOB --build N`.
This saves the leg's console under `tmp/jenkins-pilot-evidence/`. Use `python3 scripts/jenkins.py artifacts --job JOB --build N` for the compile log and xcresult, Swift
JUnit XML or Python `selftest-logs.zip`.

## Historical TeamCity results

TeamCity is paused. For current failures follow the [Jenkins procedure](ci.md).

From the repository root, use the SSH-backed `python3 scripts/teamcity.py status`.
Replace `ID` with the numeric build ID. Run `python3 scripts/teamcity.py chain --build ID`
for Verify, then `python3 scripts/teamcity.py failures --build ID` for the failed leg.
Use `python3 scripts/teamcity.py log --build ID --lines 80` for the console
(copy under `tmp/teamcity/`). For the Python leg inspect `selftest-logs` with
`python3 scripts/teamcity.py artifacts --build ID --path selftest-logs --get-all --out-dir tmp/logs/ID`.
Check the [leg definitions](../.teamcity/settings.kts) for other artifact paths.
