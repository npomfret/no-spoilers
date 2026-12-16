---
name: localization
description: Any visible, spoken or accessible text in a web or native app, such as labels, tooltips, toasts, alerts, empty states, permission prompts, notifications, dates, numbers and plurals. Use when adding, rewording, renaming or formatting that text, checking translations are in sync, or for translations, languages, locales, i18n, string catalogues, right-to-left layout and text that must fit. Not for error mapping, serialization, developer logs, or renaming code identifiers or columns.
---

Read `docs/localization.md` for the project’s string sources, translation tools and checks before changing copy.

### Project workflow

Project-owned translation skills, rules, specialists, catalogues, supported languages,
terminology and tooling take precedence for their project's workflow. This standard
supplies the common policy under them and never replaces them.
### Common policy

- Every user-visible, announced or spoken string comes from the platform's message catalogue. That covers accessible names and hints, tooltips, placeholders, errors, notifications, empty states, widget text and permission-prompt strings.
- Use the project's existing maintained catalogue and formatting mechanism. Do not introduce a second one and do not impose a web library on a native app or the reverse.
- IDs name meaning, not wording or location in the layout. Keep them stable; change the source text of an ID only when the meaning is unchanged, otherwise add a new ID and remove the old one.
- A message is a whole sentence or phrase. Never assemble translated sentences from fragments, concatenation or separately translated labels; word order differs by language. Use named placeholders (positional specifiers only where the platform requires them) and plural/select rules for counts and variants, including languages with more than two plural forms.
- Give translators context: a comment or description for ambiguous, short or placeholder-heavy messages, and keep terminology consistent with the project's existing translations.
- Format numbers, currency, dates, times, durations, lists, units and names with the locale-aware formatter of the platform. Do not hard-code separators, date orders, `en_US`-style locales or 12/24-hour assumptions in user-facing formatting. Fixed locales remain correct for machine formats and tests.
- Allow translated text to grow by at least a third. Avoid fixed text dimensions and truncating the only label. Prefer leading/trailing over left/right and let layouts mirror for right-to-left languages.
- Put no words in images, icons or CSS glyphs. Provide translated alternative text or accessible names where an image carries meaning.
- Preserve user-entered text exactly: do not translate, normalise or re-case it.
- Server text shown to people is either localized by the server for the viewer's locale or sent as a code or catalogue ID that the client renders. The server needs the viewer's locale for the first form. Developer-only text (logs, exceptions never displayed) is not localized.
- Icon controls need localized accessible names and matching tooltips (UI skills own the icon policy).
- Keep source-locale UI-test conventions: tests locate by literal source-locale text and launch with the source locale (iOS: `-AppleLanguages (en) -AppleLocale en_US`). Layout checks for other languages are separate runs, not changes to those tests.
### Translation-maintenance workflow

Follow the project’s documented sequence when it differs from the steps below.

1. Identify the source language, supported languages and affected surfaces, including extensions, permissions and server text. Check project documentation, catalogues and publishing settings. Ask if the supported languages are unclear (D1).
2. Find the project's workflow before editing: owned skill, rule, command, specialist, translation CLI, docs, tests. Use it. Ask or stop if it cannot complete the work; do not add bypasses, skip lists or fallback hacks.
3. Update the source language first, with meaning-based IDs and context comments.
4. Find the delta: missing, stale, new and `needs_review` entries per target language using the project's tooling (diff/sync command, String Catalog state, key tests). Do not hand-edit generated or extracted rows when a project editor exists.
5. Translate whole messages with project terminology and context. Keep placeholders, markup and product/brand names exact. No TODO text, copied English or machine placeholders in a target language, except protected names.
6. Validate structure with the project's checks: key parity, placeholders, plural categories required by each locale, empty values, typed-key or compile checks, source-locale UI tests. Structural checks show shape, not linguistic accuracy.
7. Check changed screens with long text, right-to-left layout where supported and the actual translations for delivered languages. Pseudo-locales provide an initial layout check only.
8. Review: structural checks do not show linguistic accuracy. Say so in the report, state which languages were translated by the agent and which were reviewed by a person, and flag low-confidence terms. Agent translations of a language nobody reviewed are reported as unreviewed.
9. Report: IDs added, changed and removed; languages and their state; checks run and outcomes; anything unverified.
### Web mechanisms

- Keep the project's library: FormatJS/react-intl (ICU), i18next/react-i18next, or its custom module. Use FormatJS/ICU only when there is none. Do not mix two in one app.
- One translation module; components use its hook or helper, not raw library calls. Prefer typed message IDs so a missing ID fails at build time.
- Catalogue formats in use: ICU strings in `en.json` or TypeScript objects (react-intl), `{{name}}` interpolation with `_one/_other` suffix plurals (i18next). Follow the project's.
- Map dynamic domains through explicit lookups. Where tooling scans source for key usage, use literal keys in those lookups so it can find every message.
- Set `lang` and `dir` on the document from the active locale. Give locale-formatting calls the active locale, not `undefined` or a hard-coded `en-GB`.
- Check components for literal copy using the project’s lint rule where available and manual review elsewhere.
- Follow the project’s browser testing workflow for layout checks. Keep ordinary tests in the source locale.
### Native mechanisms (Apple platforms)

- Use the project's String Catalogs (`.xcstrings`) and platform APIs: `String(localized:)`, `LocalizedStringResource`, `LocalizedStringKey` in SwiftUI, `bundle:` for package and extension code. Each target that shows text (app, widget, extension, Info.plist via `InfoPlist.xcstrings`) has its own catalogue or an explicit shared one.
- Plurals and device/width variants use catalogue variations, not code branches such as `count == 1 ? ...`. Dynamic messages take arguments and format specifiers, with positional specifiers when order may change.
- User text uses `Text(verbatim:)` or `String(format:)` only for non-translatable data (song titles, identifiers), as project rules allow.
- Dates, numbers and durations use `FormatStyle`; fixed-locale formatters (`en_US_POSIX`) only for machine formats.
- Keep extracted or tool-owned catalogue rows to the project's editor or `xcstringstool` sync; do not hand-edit them where a project rule forbids it.
- Accessibility labels, hints and values go through the same catalogue.
- If the target has no catalogue yet, follow the project guide to establish one for new or changed copy (D3). Verify extraction and lookup in the owning bundle before translating.
- Layout checks use `-NSDoubleLocalizedStrings YES` and `-NSForceRightToLeftWritingDirection YES` runs as smoke tests, and real translated runs for delivered languages.
- Do not use web libraries, JSON catalogues or i18next conventions in native code.
### Decisions

Decided by the user (2026-11-19):

- D1: Agents may write translations for the project's supported languages, using project terminology and context, and must list every new or changed translated string in their report for optional human review. Supported languages still come from the project, never from the agent.
- D3: In a project where localization applies and that is English-only today, new and changed UI text goes into a message catalogue. Migrating existing hard-coded text is not required by this standard. Projects where localization does not apply are unaffected.
- D4: No single web library is mandated. Existing projects keep theirs; new projects choose one already used in the fleet (i18next or react-intl).
- D5/D6: Admin and internal interfaces are in scope. Player-visible game HUD text is in scope; debug-only overlays are not.

Decided by the managing agent under the owner's delegation (2026-11-27: agents get the freedom a regular developer has in the project):

- D2: This standard adds no gate on untranslated or `new` catalogue entries; the report lists them. Project checks that already fail on them stand. Whether a release needs every supported language complete is the project's call.
- D7: No migration of existing server text is required. New server display text follows the form the server already uses; where it uses neither or both, send codes the client renders when the client has a catalogue, otherwise localize for the viewer's locale.
- D8: No shared structural-check tooling. Use the project's own checks; where a change needs a check the project lacks, add it to the project's existing test suite.
- D9: App Store listing and metadata are release content, outside this standard; the project's release tooling and owner handle them.
- D10: Each project chooses where to run the real-language layout checks in step 7 and whether to include them in CI.

*Generated from `npomfret/agent-standards`. Edit the standard there, not this copy.*
