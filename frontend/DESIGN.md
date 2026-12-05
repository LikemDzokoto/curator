# Curator design system

Decided in the design grilling on 5 Dec 2026. Tokens live in `src/index.css`. This file says why they are what they are and how to use them.

## Who it is for

A hackathon judge, looking at it once. It has to read as a finished product, not a proof of concept: every number real, every state designed, nothing that looks like a template.

## Personality

Friendly DeFi on the surface, a pro trading terminal underneath.

- **The ground and the voice:** warm black and cream text, heavy condensed headlines, frosted glass on the layers that float, pill shapes, an Apple-like calm.
- **The greens and the structure:** mint, sage, deep green, teal and pink-red results, dense panels, numbers in monospace columns that line up.
- **The life:** The page is never still: the par race replays, the countdown ticks, numbers roll when they change.

It must not look like Mandate (the pre-event app: Uniswap pink, Geist, a stacked dashboard). The idea in one line: a black room lit by green.

Dark only. No light theme.

## Colour

Black is the ground; green is light. Warm black and cream carry the page, and the greens appear only where something is lit or alive: the hero horizon, the dither field, actions, the selected vault, results.

| Token | Value | Use |
|---|---|---|
| `bg` | `#0a0a09` | Page ground, a warm black. |
| `well` | `#060605` | Insets: inputs, chart wells, code. |
| `raise` | `#0b1d19` | Deep green. Panels are deep-green glass (`.panel`: green gradient, 22px blur, mint hairline) floating on the black page. |
| `raise-2` | `#123029` | Rows, chips, hover fill inside a panel. |
| `line` / `line-2` | mint at 11% / 20% | Hairlines and stronger dividers. |
| `fg` | `#f5f3ee` | Primary text and numbers, a cream. |
| `fg-2` | `#cfcdc7` | Secondary text. |
| `fg-3` | `#8f8e8a` | Labels, captions. Lowest level for text people must read. |
| `fg-4` | `#5c5b57` | Axis ticks, disabled, decimals we dim. |
| `accent` | `#97fce3` | Mint. Primary buttons (black `ink` text on it), focus, the selected vault, the runner. |
| `accent-hi` | `#b9fdec` | Accent hover. |
| `deep` / `sage` / `sage-hi` | `#0f3933` / `#447259` / `#77b694` | The horizon glow, the par track, secondary chart lines. |
| `good` | `#50d2c1` | Beat doing nothing, cleared, settled positive. Teal. |
| `bad` | `#ed7088` | Lost, refused, knocked over. Pink-red. |
| `warn` | `#f5c26b` | Stale, slow RPC, open receipt. |
| `hero` | radial from below: `#77b694 → #447259 → #0f3933 →` black | A green gradient turned into a horizon. Its strength is `--earned`. |

Each of `accent`, `good`, `bad` and `warn` has a `-tint` at 10-12% for chip and row backgrounds.

**The green is earned.** `--earned` (0 to 1) comes from the share of the last ten settled receipts (both vaults) that beat doing nothing: `0.6 + 0.4 × share`. It sets the strength of the hero horizon and the brightness of the dither field. Losses also push the field toward pink-red. With no settled receipt yet it sits at 0.8. Only real receipts drive it.

Rules:
- Mint means "you can act here" or "this is selected". Teal and pink-red mean results only.
- The horizon glow and the dot field belong to the hero. Panels are deep-green glass with mint hairlines; the page behind them stays black.
- The earned green never drops below strong: `--earned` runs 0.6 to 1 (0.8 with no data). Round 5 found the dimmer range let the black swallow the green.
- Token marks (ETH, USDC) keep their own brand colours.

## Type

- **Archivo** (variable, weight 800, width 88%) for headlines and the hero stat only: the `.display` utility, line height 0.95.
- **Inter Tight** (variable) for all other text. Weights 400, 500 and 600 only.
- **JetBrains Mono** (variable) for numbers, amounts, addresses, hashes and countdowns. Always with tabular figures (the `.num` utility), so columns line up and rolling digits don't jitter.
- Scale (px): 11 / 12 / 13 / 14 (body) / 16 / 20 / 28 / 44 / clamp(44-72) for the hero stat.
- Display sizes use `-0.035em` tracking. Decimals and units after a big number are dimmed (`fg-4`), as in `+1.05 pts`.
- `.eyebrow`: mono, 11px, uppercase, `0.12em` tracking. For panel titles in the terminal.

## Shape and surfaces

| | Radius | Surface |
|---|---|---|
| Terminal panel | 12px | `raise`, 1px `line`, solid |
| Row, chip, input | 10px | `raise-2` or `well` |
| Floating layer (nav, ticket, toast, modal, popover) | 22px | Glass |
| Buttons, pills, status chips | 999px | Filled |

**Glass** (`.glass`): `rgb(12 13 12 / 0.58)`, `backdrop-filter: blur(20px) saturate(1.4)`, 1px border at cream 9%, a 1px white-6% inner highlight on the top edge, soft shadow below. Glass is used only on things that float over other content. Data panels stay solid so numbers stay sharp and scrolling stays fast.

Spacing is a 4px grid. Panels gap 8px inside the terminal and 24px between page sections.

## Layout

Superseded by UX.md (pages, flows, components). The terminal layout below was the first idea; its parts now live on the Agent profile.

### First idea (superseded)

The page is a trading terminal, not a stacked dashboard.

1. **Glass nav pill**, floating and centred: Curator wordmark, Terminal / Leaderboard / Docs, network chip, Connect.
2. **Hero band**, short (about 40vh): one live stat counting up (share of settled receipts that beat doing nothing), one line on what Curator is, on black, lit from below by the green horizon, with a dithered field drawn in mint (calm) shifting to pink-red (losses). How green it gets is earned (see Colour).
3. **Terminal**, filling the viewport below:
   - **Left (about 280px): vault list.** Each row has the ENS name, status dot, score vs doing nothing and a sparkline. The selected row gets an accent edge and glow.
   - **Centre: the selected vault.** Par race on top (each settled receipt is a post, a beat clears it, a loss knocks it over), then tabs: Decisions / Receipts / Limits / Name record. A refusal shows as a stamped row in Decisions, visible without scrolling at 1280x800.
   - **Right (about 340px): the ticket.** Glass, sticky. Deposit / Exit segmented control, amount input, what you get, then the action. Wallet states (no wallet, wrong chain, rejected) live here.
4. Under 1024px the columns stack: ticket becomes a bottom sheet, the vault list becomes a horizontal scroller.

`/curator` and the leaderboard keep their current layout and take the new tokens. Old Mandate screens stay reachable and are restyled only.

## Motion

Everything animates transform and opacity only, and everything respects `prefers-reduced-motion` (end state shown at once). Default easing is `--ease` (`cubic-bezier(0.23, 1, 0.32, 1)`). Durations: 120ms for press, 200ms for hover, 320-600ms for entrances, up to 7s for the race replay.

Built in this order. Whatever isn't finished by Sun 6 Dec 10:00 UTC is dropped.

1. **Par race and countdown.** The race, the pressure field and `Ticker` / `Countdown` (`src/components/c/`). Runner and trail in `accent` (mint), cleared posts `good`, knocked posts `bad` and fall over (rotate 68deg, 460ms), dashed next post pings while it waits.
2. **Refusal stamp.** When a refused move appears: a `bad` outlined "REFUSED" stamp drops in at 1.4x scale and -8deg, lands at 1x with a short shake (2 x 280ms), then the bound that was broken is underlined.
3. **Receipt settling.** An open receipt shows a breathing dot. On settle it flips: positive result counts up in `good` with a small rise, a loss counts down in `bad` and the row tints for 1.2s.
4. **Score count-up.** Every headline number uses `Flow`: counts up from 0 once on first view (750ms ease-out), then only the changed digits roll.
5. **Ticket morph.** Deposit / Exit control slides its pill indicator. The panel height animates between modes. The action button shows pending, success (check pops in) and failure (shake).
6. **Vault row hover and press.** Hover lifts the fill to `raise-2` and brings in a faint accent edge (200ms). Press scales to 0.98 (120ms).
7. **Entrances.** Page fades up 10px (320ms). Panels stagger in 40ms apart. New rows slide in at the top.

Always-on: live dot pulse on the network chip, skeleton shimmer while loading (never placeholder figures), arrow nudge on link hover.

## Accessibility

- Text contrast: `fg-3` or brighter on `raise` for anything a person must read (above 4.5:1). `fg-4` only for decoration and dimmed decimals next to a readable number.
- Focus ring: 2px `accent`, 2px offset, on every interactive element.
- Rolling numbers keep a visually hidden copy of the full value for screen readers and tests.
- Results are never told by colour alone: cleared and knocked also differ in shape, and refused has the word.
