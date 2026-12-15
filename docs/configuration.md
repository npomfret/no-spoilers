# Configuration

[NoSpoilersConfig](../NoSpoilersCore/Sources/NoSpoilersCore/NoSpoilersConfig.swift)
owns the app group, widget kind and production schedule feed. The existing
capture override can redirect that feed. Check the fetcher's override
indicator before interpreting [widget logs](troubleshooting.md).
Keep shared identity stable across targets. Verify the affected
[app and widget builds](guides/building.md).
