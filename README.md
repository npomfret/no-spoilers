# No Spoilers

**[nospoilers.app](https://npomfret.github.io/no-spoilers)** is a spoiler-free Grand Prix weekend timeline for iPhone and macOS. It shows past sessions ready to watch, a countdown to the current or next session, and the rest of the weekend at a glance.

The spoiler guarantee is architectural: results, standings and driver news are never requested or stored in the data model. The schedule comes from the community-maintained, schedule-only f1calendar.com feed. OpenF1 is queried only to confirm that a session has finished during the grace window after its scheduled end.

[Privacy policy](https://npomfret.github.io/no-spoilers/privacy.html)

## Install

Both apps are available under one [App Store listing](https://apps.apple.com/gb/app/id6761343835). The iPhone app went live on 2026-09-02. The apps require iOS 26.4 or macOS 26.2; the shared package supports iOS 17 and macOS 14.

## Development

Open the Xcode project in `NoSpoilers/`. The apps and widget use the `NoSpoilersCore` Swift package, with no dependencies beyond the Swift standard library and Apple frameworks. The iOS app and widget use an App Group shared container.

- [Architecture and important code](docs/guides/important-code.md)
- [Builds, CI, releases and screenshots](docs/guides/building.md)
- [Testing](docs/guides/testing.md) and [Swift patterns](docs/guides/swift-patterns.md)
- [Design and brand](docs/guides/brand.md)
- [Agent instructions](AGENTS.md) and [current tasks](tasks/)
