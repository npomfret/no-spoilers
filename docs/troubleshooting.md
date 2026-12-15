# Troubleshooting No Spoilers

## Stale widgets, missing finish confirmations or app errors

Start with the [device and archive guide](guides/troubleshooting.md). Select the
affected Mac, simulator, iPhone or log archive. Compare each process’s launch
and refresh times in the same collection before diagnosing a stale widget.
Use the decoded audit events to avoid exposing race results.

## TeamCity failures

From the repository root, use the SSH-backed `python3 scripts/teamcity.py status`.
Replace `ID` with the numeric build ID. Run `python3 scripts/teamcity.py chain --build ID`
for Verify, then `python3 scripts/teamcity.py failures --build ID` for the failed leg.
Use `python3 scripts/teamcity.py log --build ID --lines 80` for the console
(copy under `tmp/teamcity/`). For the Python leg inspect `selftest-logs` with
`python3 scripts/teamcity.py artifacts --build ID --path selftest-logs --get-all --out-dir tmp/logs/ID`.
Check the [leg definitions](../.teamcity/settings.kts) for other artifact paths.
