# Forge design language

Forge is a warm, friendly, futuristic health app. Modern, sleek, usable at a
glance — from a first workout to competition day. Typography is San Francisco
(SF Pro, the system face) through `ForgeFont` / `ForgeType`; web pages use the
same stack with Segoe UI as the Windows fallback. Use the named roles; do not
hand-set faces, sizes, weights, or tracking. The ARIA mark is unchanged.

## UI standard: no AI slop

The UI must never look like generic AI-generated slop. It must use the design
tools, assets and creation capabilities already provided — Forge's existing
design system, tokens, typography, procedural ARIA mark and components — and
match or exceed the high bar the existing front end already sets. Elevate what
exists; don't replace it with generic gradients, stock glassmorphism, emoji
filler or template layouts.

## This is your interface

No HUD look anywhere. Iron Man / Tony Stark suit aesthetic is rejected. The
direction is personal and grounded: "this is your interface, this is who you
are." Every page should feel like an interface. The UI should feel like it
deserves to be there — tesserae, a solid sweep, hairline plates. Never cockpit
chrome, scanlines, tick dials, brackets, a reticle, or a suit overlay.

## One card anatomy

Build on the card-based structure. Every screen uses the same anatomy:

- **Page** — `ForgeScreenStack` + `ForgePageHeader` (Home's greeting is the
  personal exception, still on the same spacing rhythm). Long pages pass
  `lazy: true` so cards below the fold are not built on first paint.
- **Card** — `forgeContentCard`: `ForgeLayout.cardPadding` (24) inside a
  tessera at `Radius.xl`, hairline edge, no wash, no halo. Compact banners
  pass `ForgeLayout.compactCardPadding`.
- **Header** — `ForgeCardHeader` (uppercase eyebrow + optional meta / text
  link). Nested tiles use `forgeWell`, not a second card API.
- **Spacing** — `ForgeLayout` only (`sectionGap` 16, `blockGap` 16,
  `rowGap` 12, `tileGap` 8, `pairGap` 4).

Deleted HUD pieces, duplicate widgets, and pre-rewrite chrome must not
resurface. `scripts/check-legacy-ui.py` (Repo Hygiene) fails if
`HudChrome`, `AriaOrb`, `HomeAuroraBackground`, `forgePlate`,
`forgeGlassCard`, `ForgeLoadingState`, `PremiumPrimaryButton` (Swift),
`PrimaryCTA`, or `ForgeEmptyState` call sites return.

## Component index

Reach for these before writing a new view. One component per job; if none
fits, extend the closest one rather than adding a sibling. Files are under
`ForgeSwift/ForgeSwift/`.

| Job | Use | Not | Where |
| --- | --- | --- | --- |
| The one main action on a screen | `ForgePrimaryButton` (`.energy`) | a hand-built `Button` with a fill | `ForgeNavigation.swift` |
| Onboarding, sign-in, sign-up CTA | `ForgePrimaryButton(variant: .paper)` | `PrimaryCTA`, `PremiumPrimaryButton` (deleted) | `ForgeNavigation.swift` |
| Supporting action | `ForgeSecondaryButton` | a second primary button | `ForgeChrome.swift` |
| Toolbar or header icon | `ForgeIconButton` | a bare `Image` in a `Button` | `ForgeNavigation.swift` |
| Status or label chip (not tappable) | `ForgeChip` | | `ForgeChrome.swift` |
| Selectable chip, filter | `ForgeChipButton` | `ForgeChip` in a `Button` | `ForgeChrome.swift` |
| On/off setting | `ForgeToggle` | `Toggle` with custom tint | `ProfileComponents.swift` |
| Card | `.forgeContentCard()` | `forgeGlassCard` (deleted), `forgeCard(` | `ForgeChrome.swift` |
| Card header | `ForgeCardHeader` | a custom eyebrow `Text` | `ForgeChrome.swift` |
| Tile inside a card | `.forgeWell()` | a nested card | `ForgeChrome.swift` |
| Icon in a circle | `ForgeIconWell` | | `ForgeChrome.swift` |
| Whole-screen or section empty state (icon, serif line, optional CTA) | `ForgeEmptyStateCard` | `ForgeEmptyState` (deleted) | `ForgeNavigation.swift` |
| Empty state inside a card (title over a line) | `ForgeEmptyNote` | | `ForgeChrome.swift` |
| Loading inside a card, with a sentence | `ForgeSkeletonWell` | `ForgeLoadingState` (deleted), a bare `ProgressView` | `ForgeChrome.swift` |
| Loading placeholder shaped like content | `ForgeSkeletonBlock` | | `ProfileComponents.swift` |
| Load failed, with retry | `ForgeErrorState` | an alert | `ForgeChrome.swift` |

**Button states.** `ForgePrimaryButton` and `ForgeSecondaryButton` take
`isLoading` (spinner, taps ignored, VoiceOver says "Loading") and respect
`.disabled(_:)`: both primary variants turn to a `surfaceElevated` fill with
dim text, and the secondary fades to `ForgeDS.disabledOpacity` (0.45).
Disable for a missing input; use `isLoading` while the action runs. Custom
buttons on `ForgePressStyle` fade the same way when disabled.

**Web.** The web app's primary button is `PremiumPrimaryButton`
(`src/components/brand/premium-atmosphere.tsx`); its colors are the CSS
variables in `src/app/globals.css`, checked against
`shared/design-tokens.json` by `scripts/check-design-tokens-frontend.ts`.

## Tokens, not literals

Colors, type, spacing, radius and icon sizes come from
`shared/design-tokens.json` through `ForgePalette` / `Color.<token>`,
`ForgeType`, and `FDS` (app) or `ForgeDS` (watch, widgets). Icon glyph sizes
are `FDS.Icon` (11, 12, 14, 16, 18, 22); the 2 pt step is `Spacing.xxs`.

`scripts/check-design-literals.py` (Repo Hygiene) counts hardcoded colors,
`.system(size:)` fonts, and Tailwind arbitrary sizes per file and fails when
a file gains one over `scripts/design-literals-baseline.json`. When you
remove literals, run it with `--update` so they cannot come back.

## Be creative, don't cross the line

Within the one card anatomy, take swings on composition, data visualization,
personal touches, celebratory micro-moments, and empty states so the
interface feels distinctive — not a template dashboard. A win lights a
tessera. Readiness is a sweep on that picture. Empty states show the same
picture unlit. A closed day is a haptic plus a still mosaic, not confetti.

Never cross: typography, the ARIA mark, HUD, AI slop, resurrected legacy,
always-on animation, "recovery" wording, or diagnosis. Keep what already
works.

## Signature shapes

- **Tessera** — continuous rounded rectangle at `Radius.lg` (18). Cards, mosaic
  tiles, and plates are tesserae of one picture, not competing widgets.
- **Sweep** — a circular arc with round caps. Readiness and progress are one
  solid band. The arc length is the data.
- **Capsule** — chips, Skip, Got it. The only fully round rectangle.
- **Hairline** — 0.5–0.8 pt stroke. Never brackets, scanlines, tick dials,
  Iron Man / Tony Stark suit chrome, or a HUD overlay.

## Surfaces

- One step of elevation: `background` → `surface` → `surfaceElevated`.
- Flat plates. No aurora wash, no halo, no stacked glass.
- A hairline edge, not a glow. Idle screens sit still.

## Color behavior

- Ember is energy, never guilt.
- Miss / rest uses steel-light, never alert red.
- Color fills the sweep; idle surfaces stay quiet.
- One accent note per surface. No gradient costume.

## Motion grammar

- Event-only: a tap, a log, new data. Nothing loops while idle.
- Three springs (`snappy`, `smooth`, `gentle`) and one sweep.
- A progress win is a haptic plus a hairline pulse — not always-on animation.
- Ghost hands are a still pose. Reduce Motion becomes an opacity crossfade.

## Mosaic as the core visual motif

Life is one picture of tesserae: Sleep, Train, Water, Move, Habits. A win
lights one tessera. Readiness is one solid sweep on that picture. Hobbies and
free days count too. Tutorial, Home, and Progress read the same mosaic.

## Interaction patterns

- One primary CTA. Skip always visible on teaching.
- The first-run tour is one idea per screen. Next advances. It does not ask the person to hunt through tabs.
- Conversational ARIA, not a form wall. Optional fields stay skippable.
- 44 pt taps. VoiceOver names the tessera (title, number, fill).
- Coach copy, never diagnosis. Crisis hands off to real resources.

Lockstep: `ForgeDesignLanguage`, `ForgeDS`, `shared/design-tokens.json`.
