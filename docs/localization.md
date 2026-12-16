# Localization

Use the owning Swift strings file in [iOS](../NoSpoilers/NoSpoilers/Strings.swift),
[macOS](../NoSpoilers/NoSpoilersMac/Strings.swift), the
[widget](../NoSpoilers/NoSpoilersWidget/Strings.swift) or
[shared core](../NoSpoilersCore/Sources/NoSpoilersCore/Strings.swift).
Keep these entry points and their [ownership rules](guides/swift-patterns.md#strings-and-localisation).
Shared messages belong in core. Target-private messages stay in their target.

The Swift files centralize English today. Xcode prefers String Catalogs,
but the project has no tracked catalogue yet. For new or changed copy,
establish the owning target’s catalogue before translating. Check that
the build extracts the message and the consuming target loads it from
the right bundle. For dynamic phrases such as a countdown, keep the
format function in Swift and localize the whole phrase with its arguments.
A function returning plain English alone does not establish extraction.
Unchanged copy can stay in place.

Check dynamic countdowns and
session counts in the affected target. Use [build wrappers](guides/building.md)
and [widget verification](guides/testing.md).
