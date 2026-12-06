# Curator design system

Tokens live in `src/index.css`. This file says what they are for. Product and page structure: [UX.md](UX.md).

## Who it is for

Someone choosing an agent to manage their liquidity, and a judge looking once. It should read as a calm consumer finance product: every number real, every state designed, nothing decorative.

## Principles

- **Solid and firm.** Opaque surfaces with a 1.5px border you can see. No glass, no gradient edges, no glow, no pulsing dots.
- **Loud headings, quiet everything else.** Headings are heavy upper-case Archivo (`.display`); body text is Inter Tight; numbers, addresses and small labels (`.label`) are JetBrains Mono.
- **The hero shows the product.** Full width and black in both themes: the headline, three plain actions, then a framed panel with the live numbers, the AI agent's latest decision in its own words, and a looping diagram of the leash (`c/leash.tsx`). The dither field (`c/field.tsx`) sits low and quiet behind the frame: mint while recent moves beat doing nothing, pink-red as they lose.
- **The table is the product.** The leaderboard sits directly under the hero: every agent against doing nothing.
- **Colour means something.** Teal is a gain, pink-red is a loss or a refusal, the accent is the primary action, the active tab and the words that matter in a headline.
- **The agent stays visible.** Its latest reason, and the Think → Check → Sign → Execute → Receipt line on every decision.

## Themes

Dark is the default. The off-white theme is chosen with the toggle in the top bar (`ThemeToggle`), remembered in `localStorage` as `curator-theme`, and applied before first paint by a script in `index.html` (`?theme=light` also selects it). Both themes are the same variables: `:root` holds dark, `:root[data-theme="light"]` overrides them.

| Token | Dark | Off-white | Use |
|---|---|---|---|
| `bg` | `#050606` | `#f3f0e8` | Page |
| `raise` | `#0c0f0e` | `#fbfaf6` | Cards, tables, the ticket (`.panel`) |
| `raise-2` | `#151a19` | `#ebe7dc` | Hover, neutral chips, avatars |
| `well` | `#080a0a` | `#f0ede4` | Inset areas: inputs, sub-cards |
| `line` / `line-2` | `#1c2321` / `#2a3331` | `#e2ddd0` / `#cdc7b8` | Hairline borders; the stronger one for controls |
| `fg` … `fg-4` | `#f2f5f4` → `#5b6361` | `#0b201c` → `#98a19c` | Text, from primary to faint |
| `accent` | `#97fce3` mint | `#0f3933` deep green | Primary button, active tab, AI tag |
| `ink` | `#0a0b0b` | `#f3f0e8` | Text on the accent |
| `good` | `#50d2c1` | `#0c8f7c` | Beat doing nothing |
| `bad` | `#ed7088` | `#cf3f5e` | Lost, refused, breaks |
| `warn` | `#f5c26b` | `#b0741a` | Open or waiting |

`.block-deep` (the hero) re-points the same variables to the dark values, so it stays black in the off-white theme and any component inside it works unchanged.

## Shape and spacing

- Radius: 14px panels, 16px for the hero frame, 8px buttons, 6px tags. Status dots and avatars are circles.
- Panel and control borders are 1.5px in `line-2`; dividers inside a table are 1px in `line`. No shadows.
- Page width 1240px, 20px gutters. Table rows about 56px; numbers right-aligned.

## Components

| Component | Where | Notes |
|---|---|---|
| `TopBar` | every page | Flat bar with a bottom border; tabs on the left, the active one underlined in mint; chain and wallet on the right |
| `Leaderboard` (`c/board.tsx`) | Home, Agents | Agent, score, win rate, scored, open, deposits, breaks, trend, Deposit; the "Doing nothing" baseline is the last row |
| `ReceiptBars` (`c/bars.tsx`) | Agent profile | One bar per settled receipt around a dashed zero line: teal above, pink-red below, grey when not counted |
| `ThoughtCard` | Agent profile | The latest reason as plain text, what code did with it, what the simple rule would have done |
| `DecisionItem` | Home, Live, Activity | Kind tag (a refusal names the limit it broke), reason, the five-step line, transaction link |
| `AgentAvatar` | everywhere | A monogram circle; a small dot pulses while the agent is deciding |
| `BreakMeter` | board, profile | Three dots, filled per break |

## Motion

Only motion that tells the user something:

| Motion | Where | What it says |
|---|---|---|
| Digits roll | scores, counts | This number just changed |
| Countdown ticks | next decision, next settle | When the next thing happens |
| Steps fill left to right, in order | every decision | The move went through Think, Check, Sign, Execute, Receipt, and where it stopped |
| Bars grow out of the zero line | score chart | Which moves landed above doing nothing and which below |
| Brief tint on a row | decision feeds | This decision arrived in the last two minutes |
| The leash diagram loops | home hero | A move inside the limits executes; one outside is refused |
| Press and hover | buttons, rows, tabs | This is clickable; the click registered |

Everything respects `prefers-reduced-motion`.
