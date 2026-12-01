# The token spec

Every design decision this product makes, in one place, with two bindings.

**A reskin is an edit to the values below and a rebuild.** That is the test this document is
measured against: change the accent colour, the type scale, the corner radii, the spacing rhythm,
the motion, or the icon set — one edit each — and the iOS app, the macOS popover, the menu bar
label, all four widget families and the website follow.

The two bindings:

| | Where | Shape |
| --- | --- | --- |
| Swift | `NoSpoilersCore/Sources/NoSpoilersCore/Theme.swift` | public static constants on nested enums |
| CSS | `docs/styles.css` | custom properties on `:root` |

Colour hexes live in **`BrandPalette.swift`**, which `Theme.Palette` points at. That is deliberate:
`BrandPalette` answers "what is signal red", `Theme.Palette` answers "what colour is a finished
session", and there is exactly one place a hex appears on the Swift side.

**Rebuild-time, not runtime.** No user-selectable theme, no environment plumbing. This is what lets
the menu bar label — an `NSHostingView` built by an `AppDelegate` — and the widget — a separate
process with no app environment to inherit — get the same answer as the app without anything being
injected at three roots. Revisiting that is a rewrite of the plumbing, not an extension of it.

**December schedule surfaces are a fixed night scene.** `DecemberDecoration` evaluates explicit
date/time-zone inputs and an immutable date-window configuration supplied by each app/widget root
in the local Gregorian calendar. Its annual defaults include 1 December through the end of
26 December, switching off at midnight on 27 December. Within the configured window, the main
iPhone schedule, Mac weekend popover and full-colour widgets use the seasonal colours below.
Their shared components receive a `decemberNight` value; there is no theme service, mutable global
configuration or user-selectable theme. The main app presentation requests dark appearance while
the night scene is active so system status-bar and page-control content stays legible. Settings,
About, the menu bar label and Live Activities retain their ordinary colour roles and artwork.
This treatment is Swift-only and does not change the website.

**Outside the December schedule treatment, dark mode follows the system, with no in-app toggle.** Since 2026-09-05 every
surface and text role in §2 has a light value and a dark one, and the host picks: the pairing is a
platform dynamic colour (`Theme.Palette.adaptive`), which resolves against whatever appearance is
current when it is drawn. That is what keeps this inside the rule above — the menu bar label, the
widget, the Live Activity and the app all read the same static constant and each follows its own
host, and nothing reads `\.colorScheme`. The three state colours, `attention` and
`hoverFill` do not change: the first three were measured on charcoal and clear the same bar they
clear on ivory, the other two are already system colours. Ordinary appearance has no forced colour
scheme. It took a Guideline 4 rejection to get here: in April 2026 (`398258c`) the reviewer ran
the macOS popover in dark mode and its system text went white on the light gradient, the fix was to
pin the subtree light, and the pins came off on 2026-09-05 once every surface had a dark value.

---

## 1. Palette

The raw colours. Derived from the app icon in `docs/icon.png`.

| Name | Hex | Swift | CSS | Purpose |
| --- | --- | --- | --- | --- |
| Signal Red | `#EF2B2D` | `BrandPalette.signalRed` | `--signal-red` | The brand accent, and the live-session signal |
| Deep Maroon | `#7A0C0F` | `BrandPalette.deepMaroon` | `--deep-maroon` | Dark anchor, shadows, outlines |
| Ivory | `#FFF7F2` | `BrandPalette.ivory` | `--ivory` | The warm light ground, preferred over pure white |
| Blush | `#F6D7D4` | `BrandPalette.blush` | `--blush` | Tinted headers, gradients, soft emphasis |
| Smoke | `#1F1A1A` | `BrandPalette.smoke` | `--smoke` | Dense dark text |
| Mist Grey | `#D9D2CF` | `BrandPalette.mistGrey` | `--mist-grey` | Borders and dividers that should recede |
| Success Green | `#2E9B63` | `BrandPalette.successGreen` | `--success-green` | Finished state only, never general branding |
| Upcoming Blue | `#3D7FCC` | `BrandPalette.upcomingBlue` | — | Upcoming state only |
| Secondary text | `#5F5754` | `BrandPalette.secondaryText` | `--text-secondary` | Supporting copy on ivory |
| Tertiary text | `#827876` ³ | `BrandPalette.tertiaryText` | `--text-tertiary` | Quiet copy on ivory |
| White | `#FFFFFF` | `BrandPalette.white` | — | The lift: rows, cards, the bright end of the gradient. Not a ground |

The dark set, Swift-only — the website has no dark mode. Warm like the light set, so the two
appearances read as one product; each is the dark answer to the light name beside it.

| Name | Hex | Swift | Dark answer to | Purpose |
| --- | --- | --- | --- | --- |
| Charcoal | `#171313` | `BrandPalette.charcoal` | Ivory | The dark ground |
| Oxblood | `#2F1516` | `BrandPalette.oxblood` | Blush | Tinted headers, gradients, pills |
| Graphite | `#2C2626` | `BrandPalette.graphite` | White | The lift above charcoal |
| Cinder | `#3B3333` | `BrandPalette.cinder` | Mist Grey | Borders and dividers |
| Secondary text, dark | `#B9AEAA` | `BrandPalette.secondaryTextDark` | Secondary text | Supporting copy on charcoal |
| Tertiary text, dark | `#8E8480` | `BrandPalette.tertiaryTextDark` | Tertiary text | Quiet copy on charcoal |

Primary text on charcoal is ivory, which already had a name.

³ **Tertiary text is 4.05:1 on ivory, which is short of the 4.5:1 that normal-size text wants.**
Holding the hue, `#79706E` is the value that clears it at 4.55:1. That is recorded rather than
adopted: it is a third value neither binding has ever drawn, and this role is deliberately quiet.

The two bindings disagreed on both of these until 2026-08-18 — Swift held `#6D6663`/`#918782`
against the web's `#5F5754`/`#827876`, because the web's had been renamed from `--mid` and
`--light` without anyone reconciling what they were. Contrast on ivory settled it rather than
seniority: the web pair is darker on both roles, so Swift adopted it. Supporting copy went 5.32:1
→ 6.66:1 and quiet copy 3.31:1 → 4.05:1, and one role now has one value again.

Use Signal Red sparingly — it should feel deliberate, not flood a layout. Prefer Ivory over pure
white for grounds. Success Green marks a completed session and never replaces the brand accent.

**Contrast, measured with the WCAG sRGB formula, not estimated**, and pinned to two decimal places
by `ThemePaletteContrastTests` so that this table and the code cannot drift apart.

| On the ground | Light (ivory) | Dark (charcoal) |
| --- | --- | --- |
| `textPrimary` | 16.25 | 17.42 |
| `textSecondary` | 6.66 | 8.51 |
| `textTertiary` | 4.05 ³ | 5.06 |
| `stateFinished` (success green) | **3.31** | 5.25 |
| `stateLive` (signal red) | 3.93 | 4.44 |
| `stateUpcoming` (upcoming blue) | 3.89 | 4.48 |
| `stateFinished` on a lifted row | 3.43 | 4.62 |

Almost nothing in the light palette clears 4.5:1 on ivory, and only `smoke` really passes. That is
why the state colours carry the accent bar and the badge — UI components, which need 3:1 — while
session **names** stay on `textPrimary` in every state. The dark ground is kinder to all three, which
is why the state colours did not need a dark value. **Do not draw `successGreen` on blush**: 2.60
there fails even the 3:1 bar.

## 2. Semantic colour roles

### December night

`BrandPalette` owns these fixed colours; the `Theme.Palette` overloads select them from the
explicit `decemberNight` argument. Ordinary role values and all session-state colours are unchanged.

| Use | Value | Swift palette name |
| --- | --- | --- |
| Night ground | `#09121F` | `decemberSky` |
| Light at the top of the sky | `#23344D` | `decemberSkyTop` |
| Cards and rows | `#152031` | `decemberPanel` |
| Primary text | Existing ivory | `ivory` |
| Supporting and quiet text | `#B1BBCA` | `decemberText` |
| Wordmark | `#FF454B` | `decemberWordmark` |
| Warm-white, red, green, blue, amber bulbs | `#FFD687`, `#FF5044`, `#46E88E`, `#53A3FF`, `#FFB142` | `decemberWarm`, `decemberRed`, `decemberGreen`, `decemberBlue`, `decemberAmber` |
| Snow shadow, snow, snow base | `#A9BFD9`, `#EEF6FF`, `#B7CCE5` | `decemberSnowShadow`, `decemberSnow`, `decemberSnowBase` |

The coloured bulbs are decoration and do not reuse session-state roles. Primary/supporting text
clears 4.5:1 on the sky and panels in either host appearance; `ThemePaletteContrastTests` checks
this separately from the ordinary palette. All outcome data remains excluded.

System widgets use still decoration only when full-colour rendering and the container background
are available. Tinted, clear and background-removed contexts keep their host presentation. The
rectangular Lock Screen accessory can show a monochrome snowflake when it fits beside the existing
content; the inline accessory retains its text. Widget timelines include the seasonal transitions
even during the off-season, inside the existing horizon and entry cap.

### Ordinary appearance

What a colour is *for*. Two values each where the appearance changes it, and the host picks; the
roles are the seam dark mode hangs from, and the only place a light and a dark colour are paired.

| Role | Swift | CSS | Light | Dark |
| --- | --- | --- | --- | --- |
| Primary text | `Theme.Palette.textPrimary` | `--text-primary` | smoke | ivory |
| Supporting text | `Theme.Palette.textSecondary` | `--text-secondary` | secondary text | secondary text, dark |
| Quiet text | `Theme.Palette.textTertiary` | `--text-tertiary` | tertiary text ³ | tertiary text, dark |
| Dividers | `Theme.Palette.separator` | `--border` ¹ | mist grey | cinder |
| The ground | `Theme.Palette.surface` | `--bg` ¹ | ivory | charcoal |
| The lift, at a caller's opacity | `Theme.Palette.surfaceLift` | — | white | graphite |
| A lifted row or panel | `Theme.Palette.surfaceRaised` | `--card` ¹ | lift at 65% | lift at 65% |
| A soft wash, at a caller's opacity | `Theme.Palette.surfaceTinted` | — | blush | oxblood |
| A weekend that is over | `Theme.Palette.surfaceFinished` | — | `#F4F2EF` ² | `#1D1B1B` ² |
| Finished session | `Theme.Palette.stateFinished` | `--success-green` | success green | same |
| Live session | `Theme.Palette.stateLive` | — | signal red | same |
| Upcoming session | `Theme.Palette.stateUpcoming` | — | upcoming blue | same |
| The app talking about itself | `Theme.Palette.attention` | — | system orange ² | system |
| Pointer over a menu row | `Theme.Palette.hoverFill` | — | system secondary at 10% ² | system |

`surfaceLift` and `surfaceTinted` are bases, not finished surfaces: the card multiplies the lift by
0.82/0.78/0.74 per canvas, the row by 0.65, and the three tinted callers use 0.3, 0.5 and 0.7. Those
are the opacities that were on screen when each site read `Color.white` or `BrandPalette.blush`;
naming the base is what let one edit give all of them a dark value. `NoSpoilersBackground` is
`surface` → `surfaceTinted` at 72% → `surfaceLift`, in both appearances.

¹ The web's surface names came first and are better; Swift has not adopted them. Values differ —
`--card` is white at 88% where `surfaceRaised` is 65%, because a web card sits on a photograph.

² Not in the palette and not brand colours, on purpose. `attention` means neither a session state
nor the brand; `hoverFill` is a neutral system wash behind a menu row.

**`Theme.Palette.state(_:)` is the only place a `SessionStatus` becomes a colour.** It replaced
three implementations that disagreed on hue *and* opacity, including a macOS row that drew a blue
accent bar beside an amber badge for the same session.

## 3. Canvas — the axis everything else varies along

**Swift-only.** The web has one canvas.

`Theme.Canvas` has a case per surface: `iosApp`, `macPopover`, `widgetSmall`, `widgetMedium`,
`widgetLarge` (which `systemExtraLarge` shares). Every size-dependent token is a function of it.

A case per surface rather than a density scale, because the widget's medium and large families
share one card geometry and deliberately do *not* share a type size. Anything narrower needs a
second axis beside it, which is what `NoSpoilersCardDensity` and a `compact: Bool` used to be.

**A role is only added once every canvas that draws it has a real call site to transcribe.** Roles
that genuinely do not exist on a canvas `preconditionFailure` there rather than returning an
invented value or an optional — no widget family has a next-up footer, and large widgets keep
their compact countdown/date text in the trailing badge rather than a second label line.

## 4. Space

`Theme.Space` — `xxs` 2, `xs` 4, `sm` 6, `md` 8, `lg` 10, `xl` 12, `xxl` 16, `xxxl` 20.

Eight steps on a 2pt grid, transcribed from what was on screen rather than designed. **`spacing: 0`
is not a step** — it means "no gap", an override of SwiftUI's default, and does not move when the
rhythm moves. Glyph sizes are not on this grid either: flag heights, symbol sizes and the numbered
step circles are image dimensions, not gaps.

The eleven off-grid literals found in the original audit are gone, every one rounded **down**:
9→8, 7→6, 3→2, 14→12, 1→2.

The web keeps its own spacing today. Aligning the two is not done and is the obvious next step for
this document.

## 5. Radius

`Theme.Radius` — `hairline` 2 (the session accent bar), `small` 6 (the macOS menu row hover),
`medium` 8 (the session row on every canvas).

CSS — `--radius-hairline` 2px, `--radius-sm` 6px, `--radius-md` 8px, then `--radius-lg` 10px,
`--radius-xl` 12px, `--radius-xxl` 16px.

**The small end is shared and holds the same numbers. The card end is per-surface and does not.**
That is the answer to a question this document used to leave open, and putting the two ladders
side by side is what answered it:

- **`hairline` is literally the same element.** A 3pt-wide vertical session accent bar, rounded on
  one end. Swift rounds it at 2, the web rounded it at 3, and nobody had ever compared them. The
  web moved to 2 on 2026-08-18 — the only pixel this alignment changed.
- **`small` 6 and `medium` 8 already agreed**, independently, before anyone looked.
- **Card radii are per-surface on both bindings**, so there is nothing to reconcile. `Theme.Card`
  resolves 24 / 18 / 14 per canvas alongside the padding, fill and shadow that go with each — a
  card's radius is not independently choosable from its padding. The web is one canvas with three
  block sizes and picks 16 / 12 / 10. Two ladders of three, neither derived from the other.

Before this, the web had one `--radius` and seven raw literals beside it. Every one is now a token
and every token has a call site.

## 6. Typography

**Swift-only, apart from the face.** Every role is a function of `Theme.Canvas`.

`weekendTitle`, `rowLabel`, `rowDetail`, `weekendLocation`, `weekendDateRange`, `eyebrow`,
`nextUpName`, `nextUpDetail`.

`eyebrow` is the one role with no canvas axis, because all four implementations already agreed.

Prefer semantic fonts (`.caption`, `.subheadline`) over `.system(size:)`, which does not scale with
Dynamic Type. Three absolute sizes remain and each says why in the source: the macOS popover's
session row and detail, transcribed to keep it rendering exactly as it does, and the wordmark,
which is sized against a 300pt row.

### The wordmark's face — both sides

**`BrandTypeface.wordmark(size:)` in Swift, `--wordmark` in `docs/styles.css`.** Chivo ExtraBold,
SIL OFL 1.1, bundled — `Chivo.ttf` and `Chivo-OFL.txt` ship in
`NoSpoilersCore/…/Resources/` and again in `docs/`, self-hosted rather than from a CDN.
The face was chosen
because this is the surface rejected three times under 4.1(a), so it had to be distinctive without
being sport-referential; the comparison that settled it is below.

**One face, one component, on both sides.** Swift applies it in `NoSpoilersWordmark` and nowhere
else; CSS applies it to `.hero h1` and nowhere else — `privacy.html`'s heading stays in the system
font on purpose. Spreading a display face into the reading surfaces is a separate decision and
neither binding has made it.

**Two things about it that are not obvious and will bite.** It is a variable font whose `wght` axis
defaults to 500, so the PostScript name carries the weight (`Chivo-Medium_ExtraBold`) and asking
for plain `"Chivo"` silently gets Medium. And a missing or misnamed face does not fail a build — it
renders as the system font while every command still reports success. `BrandTypeface` therefore
`precondition`s on the face resolving, and `BrandTypefaceTests` pins both the registration and the
9pt measurement the 300pt popover row was sized against.

### Why Chivo and not the other five

Measured 2026-08-26, in CoreText, each face set as the actual wordmark string at the two shipping
sizes rather than judged from a specimen. The harness reproduced the system font's 71.5pt exactly,
which is the figure `NoSpoilersWordmarkSize.fontSize` records — that is what makes the rest of the
column trustworthy.

| face | 9pt `.medium` | 15pt `.large` | vs the system font |
| --- | --- | --- | --- |
| System `.heavy` (was shipping) | 71.5pt | 117.9pt | — |
| **Chivo 800** | **65.2pt** | **113.1pt** | **−6.3pt** |
| Space Grotesk 700 | 61.4pt | 106.7pt | −10.1pt |
| Sora 700 | 69.8pt | 120.7pt | −1.7pt |
| Archivo 800 | 70.4pt | 121.7pt | −1.1pt |
| Archivo Expanded 800 | 86.1pt | 147.9pt | +14.6pt |
| Familjen Grotesk 700 | 60.1pt | 104.5pt | −11.4pt |

Chivo is built for headlines and reads as a decision rather than as a style, which is the property
that has to survive three years. It is also 6.3pt *narrower* than what it replaced, so the 300pt
popover row gained room rather than losing it and the `.medium` size did not have to be
re-decided.

Why the others lost, which is the half worth not rediscovering:

- **Space Grotesk** was the runner-up and has more character, but it is currently everywhere in
  tech and editorial. A wordmark that dates is this whole exercise a second time.
- **Archivo Expanded** is the best-looking of the six and disqualified itself on fit: the row has
  about 137pt for the centred Grand Prix name and Archivo Expanded wanted 15 of them.
- **Sora** is too close to the system font it would replace to justify the cost of registering a
  face at all.
- **Archivo** and **Familjen Grotesk** were beaten on character by the two above them without
  winning anything back on fit.

Space Grotesk, Sora and Familjen Grotesk also ship no true italic, so an italic on any of them
would be a synthesised oblique — first on the exclusion list `BrandTypeface` explains. Chivo has a
real one (`Chivo-Italic[wght].ttf`) if that is ever revisited, though the reason italic was turned
down is about 4.1(a) rather than about letterforms.

## 7. Motion

`Theme.Motion` — `hover` 0.12s and `press` 0.08s.

The Mac and iPhone schedules show countdown and local date/time together,
separated by a middle dot, when both fit the detail's proposed width; the date
names the day as an ordinal ("4th December at 09:30"). The iPhone weekend
pager's page dots sit in their own row below the pager, never over a page's
scrolling content. The macOS popover steps between weekends with previous/next
chevrons in its chrome row and offers "Current" once stepped away
(`WeekendNavigation.swift`); both apps open on `RaceWeekendResolver.homeWeekend`
and tease the next round only while the shown weekend has sessions to run. Compact details use
`departureBoardFlip` (0.4s ease-in-out) and
`departureBoardCycle` (5s holds, 0.5s between rows). `NoSpoilersDepartureBoardText`
turns its two text faces around their horizontal centre without changing their
layout footprint. Reduce Motion shows both values statically; accessibility
exposes both independently of the visual cycle. The iPhone list owns an isolated
drawing timeline so the half-second cadence does not invalidate its weekend pager.
Only its selected page animates, while active and without a sheet over it.
Widgets show a right-aligned native relative countdown prefixed with "in", with
the local weekday/ordinal day separated by a middle dot. The original `Text(date, style: .relative)`
keeps updating without periodic reloads. Widget lists use full session names and
include the local clock time when content width reaches 500pt, scaled with the
caption text size. Compact lists use short names, including SQ for Sprint
Qualifying. Small and rectangular widgets choose the full name whenever it fits
the name's actual proposed width. Inline keeps its compact name. The app rows use
the same shared adaptive name view. List rows use the canonical caption size.
Timing columns use the available row width up to 172pt in medium and 300pt in
large/extra-large: archived temporal Text must not request an ideal width with
horizontal `fixedSize`. Small widgets put the dot and date on their own line;
large and extra-large keep the countdown and date together on one line.
The single-line Lock Screen family uses native `Date.AnchoredRelativeFormatStyle`
for a shorter natural phrase, for example "Sprint in 3 days · Sat 15th"; the detailed
two-unit relative phrase can otherwise crowd out the date there. Its abbreviated
unit style also keeps "in 59 min" visible beside the date. Both forms are
composed by the same widget string factory and keep native clock updates.
Numeric content transitions animate updates; incoming row data changes stagger by
`widgetRowStagger` (0.15s). Reduce Motion and reduced luminance suppress explicit
update animation. WidgetKit controls rendering; there is no repeating flip loop.

Press is faster than hover, because a press should feel like it has already happened.
**Both feedback call sites are macOS.** The iOS pager runs its own interactive transition rather
than an `.animation(_:value:)`.

`NoSpoilersDecemberDecoration` draws snowfall, independently twinkling bulbs and a growing drift
on an isolated timeline capped at 30fps. It never publishes frame ticks into schedule state.
Reduce Motion uses a still scene; inactive iPhone scenes stop animation, and closing the Mac
popover releases its drawing. The drift stays inside the bottom space reserved by `Theme.December`.
Widget decoration is always still. These seasonal drawings do not change hover/press timings.

## 8. Icons

**Swift-only.** SF Symbols have no CSS equivalent.

`Theme.Icon` holds every symbol name, the two asset names (`appIcon`, `flag(for:)`), and
`flagFallback` — the 🏁 emoji drawn when a country has no flag asset. That last one is the entry a
symbol-set sweep would otherwise miss, because it is not a symbol name at all.

Assets are always loaded from `noSpoilersCoreBundle`, never `bundle: .module`. Both are the same
bundle; `noSpoilersCoreBundle` is the one spelling that is correct from either side of the package
boundary.

## 9. The one value this system cannot hold

**The system accent colour.** It has to be an `AccentColor.colorset` in each target's asset
catalog, and an asset catalog cannot reference Swift — so signal red's three components are
transcribed into `NoSpoilers/`, `NoSpoilersMac/` and `NoSpoilersWidget/` as JSON as well.

Change `BrandPalette.signalRed` and change those three files. Nothing will fail to compile if you
forget; the app will simply tint itself with the old red.

## Rules

- **Do not define colour constants in a target.** `BrandPalette` is the single source of truth for
  Swift; add there first, then reference.
- **Do not type a number at a call site** when a token names it. If no token fits, either the token
  family needs a new member — with a call site on every canvas — or the number is a glyph size and
  belongs at the call site with a comment saying so.
- **Do not use system colours** (`.primary`, `.secondary`, `.tertiary`) for product text. They do
  not move when the palette moves, which is the whole problem, and now that nothing is pinned light
  they would also move when the palette does not. System controls — toggles, buttons, menus — keep
  theirs; that is what following the appearance means.
- **Do not force a colour scheme outside the approved December night presentation.** `.preferredColorScheme(.light)` was how four surfaces survived
  the April 2026 rejection before the roles had dark values. A pin now hides a role that is missing
  one; give it the value instead.
- **A new role that changes with the appearance goes through `adaptive(light:dark:)`**, with both
  hexes in `BrandPalette` under their own names. Do not read `\.colorScheme` to pick a colour.
- **Every user-visible string goes through a `Strings.swift`.** Placeholder text inside a
  `.redacted` view is not user-visible copy — use `Text(verbatim:)`.
- **Both bindings or neither.** A token with a web equivalent must be expressible as a CSS custom
  property. Swift-only families are marked as such above.

## Related

- `NoSpoilersCore/Sources/NoSpoilersCore/Theme.swift` — the Swift binding. Its doc comments carry
  the per-token reasoning; this document is the map.
- `NoSpoilersCore/Sources/NoSpoilersCore/BrandPalette.swift` — where the hexes live.
- `docs/styles.css` — the CSS binding, shared by `docs/index.html` and `docs/privacy.html`.
- `NoSpoilersCore/Sources/NoSpoilersCore/SharedChrome.swift` — the components these tokens dress.
