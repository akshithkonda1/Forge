# Forge frontend review

Forge’s product UI is SwiftUI on iPhone and Apple Watch. There is no shipping
web app. The six frontend repositories below are review sources, not
dependencies: React components, Tailwind recipes, and browser gates stay out
of this tree. What lands here is the part that still applies after translating
into Forge’s design language (`docs/forge-design-language.md`).

The design language wins when a source repo’s default look conflicts with
Forge. Capsule chips, `ForgeCardHeader` eyebrows, tesserae, and the mosaic
stay. HUD chrome, glass cards, and generic SaaS dashboards stay banned.

## What each source contributes

| Source | Role | Applied here | Skipped |
| --- | --- | --- | --- |
| [affectui](https://github.com/flohoeller/affectui) | Components | Chat waiting states name the real work; transcript rows keep size; one live motion in the thinking row; composer stays the send path | React/shadcn install, agent-tree dashboards, demo “Searching the web” copy |
| [design-anti-slop](https://github.com/prathameshagrawal/design-anti-slop) | Layout structure | Prefer real product content over KPI-as-decoration; keep Forge’s mosaic because every tile is a real tessera | Landing-page brief interview, indigo/Inter banlists |
| [impeccable](https://github.com/pbakaus/impeccable) | Self review | Native audit axes: VoiceOver, 44 pt taps, Reduce Motion, lazy lists, launch cost | Browser screenshot CLI, web Core Web Vitals |
| [ui-ux-pro-max-skill](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill) | UX rules | Touch size, loading/empty/error already in ForgeChrome, reduced motion | Palette/font search that would replace Forge tokens |
| [taste-skill](https://github.com/Leonxlnx/taste-skill) | Landing pages | First-run welcome already leads with one offer and one CTA; no marketing rebuild | Eight-section marketing sites, browser look checks |
| [no-slop-ui](https://github.com/LeoStehlik/no-slop-ui) | Dashboards | Progress shows sessions and marks before range stats; long pages lazy-load cards, including chat, Cycle Support, Sleep Sounds, and Alarms | Operational-tool defaults that would flatten Forge’s mosaic, chips, or serif empty states |

## Review pass

Run this before shipping a SwiftUI change:

1. **Identity.** New chrome uses `ForgeScreenStack`, `forgeContentCard`, `ForgeCardHeader`, and `ForgeLayout`. No second card API.
2. **Waiting.** Under a second, show nothing. A known layout uses `ForgeSkeletonWell` / `ForgeSkeletonBlock`. ARIA’s thinking line names ARIA and any specialists actually consulted.
3. **Hierarchy.** The first screenful answers the page’s job. Metrics stay when they change a decision. History and records are content, not a footer.
4. **Performance.** Long transcripts and long pages use lazy stacks. The lazy stack has to be the scroll content, and page cards have to be its direct children — an eager wrapper mounts everything. Do not rebuild a whole-list model once per row. Unsaved field drafts live on the screen, not on a card the lazy stack can recreate. Release builds leave SwiftUI previews off.
5. **Access.** 44 pt taps, VoiceOver names, Reduce Motion crossfades. Idle screens sit still.

`scripts/check-frontend-perf.py` locks the performance half of this pass in Repo Hygiene.
