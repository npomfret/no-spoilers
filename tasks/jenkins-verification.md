# Migrate unsigned verification to Jenkins

Match TeamCity Compile, VerifySwiftTests and VerifyPython in the Jenkins
composite. Compare the same revision on both systems, including Release,
widget, JUnit and archived evidence. The pilot ran these commands serially.
The three repository jobs use isolated workspaces and no signing credentials.

Only remove Verify's push and nightly triggers after Jenkins passes. Keep
all TeamCity IDs, UUIDs and the manual ShipIos and ShipMacos chains with
their Verify dependency until shipping is separately approved.
