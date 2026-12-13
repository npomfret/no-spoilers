---
name: ios-ui-testing
description: XCUITest for iOS apps. Use when adding or fixing tests that launch the app, screen or page objects, accessibility labels for tests, launch-argument stubs, test plans, simulators in tests, and flaky or failing UI tests, including "add a UI test for this screen". Not for Swift unit tests that never launch the app.
---

Apply the shared UI rules to XCUITest, page objects, launch stubs and test plans.
### Shared UI testing rules

Load `test-design` for test boundaries, builders, timing audits and failure evidence.

1. **Page objects own the screen.** Give each screen, dialog and shared region one page-object class. Tests express scenarios through driver operations. Keep all UI queries, interaction, assertions and waits inside those objects.
2. **Locate by perception.** Narrow within recognisable containers by role, accessible name, label or literal source-locale text. Fix missing labels. Require exactly one match, never positional selection. Check lists as a whole. Use test identifiers only with a page-object comment explaining why perceivable lookup fails. Build fresh queries.
3. **Audit every wait.** Route all checks, including absence and framework retries, through the shared audited driver. Poll fresh state until matched or the named deadline. Never use fixed delays.
4. **Avoid snapshots.** Reserve one-off reads for diagnostics after failed polling. Assert observable behaviour, focus, semantic state and requests. Exclude styling, internals and tree snapshots.
5. **Verify navigation.** Start through a static entry point or fixture. Keep constructors wait-free. Verify visibility and readiness before acting. Wait for each effect, including modal closure and save confirmation. Return the destination after `verifyLoaded()` checks its landmarks. Name methods by outcome.
6. **Prove transitions.** Verify the initial state and resulting state through the page object. Prevent leftover state from satisfying the test.
7. **Use real input.** Never force actions, bypass handlers or retry submits, creates or deletes. Fix missed input in the app. Only an idempotent action/assertion pair may be retried while awaiting a fix.
8. **Fail early.** Poll screen identity before steps, field values around edits, validation before submission and destination landmarks. Centralise named timeouts and describe what was visible on failure.
9. **Stub external boundaries.** Install validated stubs before launch or navigation. Leave application components, hooks and models real. For mid-test changes, replace the stub, trigger the real refresh and verify the UI.
10. **Treat flakiness as failure.** Disable automatic retries. After a timing fix repeat the affected test according to observed failure frequency. Explain the count and report passes and attempts.

### Departures

Rules 3, 4, 7 and unique matching in rule 2 have no exceptions. For other departures comment with the rule, constraint and what would remove it.
### On iOS

- Keep page objects together in the UI test target. They own `XCUIApplication`, launch, element queries, assertions and device actions. Pass the application between page objects. Wait for the screen to settle after device actions.
- Enter via a static `launch(…)` on the first screen. Set the source locale (e.g. `-AppleLanguages (en) -AppleLocale en_US`), supply stub paths, launch and verify navigation title or unique landmarks.
- Use computed element properties. Narrow by kind and accessibility label, visible text or placeholder. Share label and containment queries in the page-object base. Resolve a unique `.element`. Avoid query subscripts, identifier matching, `firstMatch`, indexed elements, frames and coordinates. Document unavoidable identifier or inaccessible game-scene exceptions under rule 2.
- Give icons explicit accessibility labels. Label containers and mark headings. In SwiftUI use contained children and header traits. In UIKit set the container label and type.
- Inside the audited driver, assert the results of `waitForExistence`, `waitForNonExistence` and key-path waits. For lists or composite predicates share one helper using `XCTNSPredicateExpectation` with `XCTWaiter`. No run-loop delays, unfulfilled expectations or sleep loops. Disabling animations at launch never replaces polling.
- Never assert colours or debug trees. Use one orientation per screen. Test rotation separately only when it is the feature. Attach screenshots, logs and timings to results only when tests fail. Keep successful wait timing audits in CI logs.
- Use real input. Never tap coordinates to bypass hittability or skip the screen under test with launch arguments. Handle permission prompts under test through a SpringBoard alerts page object (`com.apple.springboard`), never `addUIInterruptionMonitor`.
- Set `continueAfterFailure = false`. Report visible texts and buttons. Forward `file: StaticString = #filePath, line: UInt = #line` from every page-object method to assertions.
- Supply an explicit stub configuration file through `launchArguments`, never `launchEnvironment`. Decode at app startup using shared `Codable` models. Use session-scoped `URLProtocol` stubs or a controlled local server. Mid-test changes require the server.
- Configure permissions, clock, location and StoreKit at launch unless testing the prompt itself. Put the `.storekit` configuration in the test plan.
- Turn off Retry on Failure in the test plan and omit `-retry-tests-on-failure`. Use `-only-testing` with `-test-iterations` for deliberate repeats.

*Generated from `npomfret/agent-standards`. Edit the standard there, not this copy.*
