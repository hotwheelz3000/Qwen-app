# DESIGN.md — Qwen

> The shared source of interface values. Read this whole file before UI work.
> Use values by role/token name. Add a missing role here and in `Sources/Qwen/Theme.swift` together.

Updated: 2026-12-06

## Direction

- **Concept:** a home studio at night: the chat is a piece of outboard gear on a dark rack, with a small hardware readout telling you what the Mac is doing.
- **Qualities:** dark and calm, precise, one bright signal colour.
- **Avoid:** glowing or pulsing lights, glass and gradients, decoration that carries no data.
- **Motion:** tight and mechanical, like a hardware button: quick compress on touch-down, short spring back with a small overshoot; level-meter bars while working; content slides in 8 pt and fades.
- **Signature details:** mono readout cells (model, route, sources, speed) drawn like segments of a hardware display; the working indicator is a three-bar level meter. Optional pool effects: none.

## Code tokens

| Platform | File | Naming |
| --- | --- | --- |
| iOS (SwiftUI) | `Sources/Qwen/Theme.swift` | `Theme.surface`, `Theme.space4`, `Theme.radiusControl` |
| Components | `Sources/Qwen/Studio.swift` | `PressStyle`, `StudioIconButton`, `Readout` |

Units: points.

## Fonts

| Role | Family | Weights | Notes |
| --- | --- | --- | --- |
| UI / text | SF Pro (system) | 400, 500, 600, 700 | Expanded width for titles and display |
| Data | SF Mono (system, `.monospaced`) | 500, 700 | Only for real data: model, route, counts, speed, code. Tabular digits. |

No other families.

## Type scale

| Role | Token | Size | Weight | Usage |
| --- | --- | --- | --- | --- |
| display | `Theme.display` | 34 | 700, expanded | Greeting, once per screen |
| h-reply | inline in MarkdownView | 20 | 700, expanded | `#`/`##` headings in replies |
| title | `Theme.title` | 17 | 600, expanded | Header title, `###` headings |
| body | `Theme.body` | 16 | 400, line spacing 5 | Messages |
| label | `Theme.label` | 14 | 500 | Buttons, activity text |
| data | `Theme.data` | 11 | 500 mono | Readouts, stats, source numbers |
| code | inline in CodeBlock | 14 | 400 mono | Code blocks |

## Color

| Role | Token | Light | Dark | Usage |
| --- | --- | --- | --- | --- |
| ground | `Theme.background` | #F3F4F2 | #0B0C0E | App background |
| surface | `Theme.surface` | #FFFFFF | #121418 | Composer, sources, code |
| raised | `Theme.raised` | #E9EBE7 | #1A1D22 | Your messages, disabled send |
| line | `Theme.border` | #D3D6D0 | #262A30 | Hairlines (never the only cue) |
| text | `Theme.text` | #111214 | #ECEDEE | Main text |
| text-muted | `Theme.textMuted` | #4C5157 | #A3A9B0 | Secondary text |
| text-faint | `Theme.textFaint` | #5F646B | #858B93 | Meta, stats, icons |
| danger | `Theme.danger` | #C2412D | #FF6B6B | Errors, always with an icon |
| accent | user setting | Lime #D4FF3A (default), Amber #FFD23F, Ember #FF7A45, Rose #FF6B9A, Violet #B79CFF, Chalk #E8E8E3, or custom | | Filled actions, readout highlight (dark only) |
| on-accent | `Color.onAccent(hex)` | #0B0C0E or white by luminance | | Ink on accent fills |

Measured contrast pairs:

| Pair | Theme | Ratio | Requirement |
| --- | --- | --- | --- |
| text / ground | dark | 16.7 | 4.5 |
| text-muted / ground | dark | 8.3 | 4.5 |
| text-faint / surface | dark | 5.4 | 4.5 |
| on-accent / Lime | both | 16.9 | 4.5 |
| on-accent / Ember | both | 7.6 | 4.5 |
| Lime text / surface | dark | 16.0 | 4.5 |
| text / ground | light | 17.0 | 4.5 |
| text-faint / ground | light | 5.4 | 4.5 |

Accent is used as text only on the dark ground; light mode shows readouts in `text`. State never relies on colour alone (status has its label; errors have an icon).

## Spacing

Scale: 4, 8, 12, 16, 20, 24, 32 (`Theme.space1` … `Theme.space8`).

- Inside a control (icon/label): 8
- Between readouts, actions: 4–8
- Inside a reply (label, text, sources, actions): 12
- Between messages: 24
- Screen padding: 16 (greeting 24)

## Radii

| Token | Value | Usage |
| --- | --- | --- |
| `radiusChip` | 8 | Readouts |
| `radiusControl` | 12 | Buttons, sources, code blocks, send button |
| `radiusField` | 16 | Composer (send button inset 4 → 12 inner) |
| `radiusBubble` | 18 | Your message (bottom-trailing corner 4) |

## Components

| Component | Size | Notes |
| --- | --- | --- |
| `StudioIconButton` | 44×44 | `plain` (surface + hairline) or `filled` (accent) |
| Send / stop | 40×40 inside the 48 pt composer | Accent when ready, raised when empty |
| `Readout` | 11 pt mono, 6×3 padding | Optional accent ink (dark) |
| Status dot | 7 pt | No glow, no pulse |

## Motion

| Token | Value | Usage |
| --- | --- | --- |
| `Theme.press` | spring 0.22 s, damping 0.62 | Press feedback (`PressStyle`: scale 0.94, dim one step) |
| `Theme.enter` | spring 0.34 s, damping 0.86 | Messages, greeting swap, readout changes |
| `Theme.exit` | ease-out 0.14 s | Removals |

Icons swap with `.symbolEffect(.replace)`. Reduce Motion keeps the dim on press and drops scale and the level-meter movement.
