<div align="center">
  <img src="logo.png" alt="SplitWatch logo" width="220">

  # SplitWatch

  **Auto-split a 10–40 man raid into 2 balanced teams for split-mechanic encounters.**

  [![CurseForge](https://img.shields.io/badge/CurseForge-SplitWatch-f16436)](https://www.curseforge.com/wow/addons/splitwatch)
  [![Wago](https://img.shields.io/badge/Wago-SplitWatch-b371ff)](https://addons.wago.io/addons/splitwatch)
  [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
  ![WoW Version](https://img.shields.io/badge/WoW-12.0%20Midnight-blue)
  ![WoW Forever](https://img.shields.io/badge/WoW-Forever%201.60-green)
  ![MoP Classic](https://img.shields.io/badge/Classic-MoP%205.5-purple)
  ![Standalone](https://img.shields.io/badge/Deps-0%20required-brightgreen)
</div>

---

> [!TIP]
> **Sources de poids disponibles :**
> - **Compteur de dégâts Blizzard** (par défaut) — DPS + HPS du compteur intégré au jeu, sans aucun addon
> - **Automatique** — le compteur Blizzard, puis Details!, Recount ou Skada s'il n'a aucune donnée
> - **Details! / Recount / Skada** — DPS + HPS lus dans ces addons
> - **Item Level (inspect)** — inspecte chaque membre du raid (~1.5s par joueur, portée 28y)
> - **Manuel** — sliders 1–100 par joueur sur l'onglet **Composition**

## What it does

SplitWatch reads your raid roster, runs a snake-distribution algorithm balanced across **tanks, healers (by HPS) and DPS (by damage)**, then applies optional **team-composition constraints** (battle-rez per team, Bloodlust per team, melee/ranged ratio, dispels…), and finally reassigns subgroups in one click via `SetRaidSubgroup`. Made for split-mechanic boss fights — Spirit Kings (MoP), and any other encounter that asks the raid to fight as two halves.

**0 required addons** — SplitWatch works standalone. DPS and HPS come from the game's own damage meter. Details!, Recount, and Skada are optional integrations: pick one in the Setup tab to use its numbers instead. Item Level mode uses Blizzard's inspect API for a zero-dependency stat-based ranking.

**Sister addon to [BossWatch](https://github.com/Timikana/BossWatch) and TankWatch** — shares side-tab navigation, gold-accent UI, and the family colour palette. Click between the three from the left edge of any panel.

## Features

- **Roster scanner** — reads your raid via `GetRaidRosterInfo` + `UnitGroupRolesAssigned`, infers role (TANK / HEALER / DAMAGER) and class
- **Snake-distribution algorithm** — tanks alternate, healers snake-distribute by HPS, DPS snake-distribute by damage; weakest player fills the gap on the larger team for uneven raids
- **Team-composition constraints** (Raid-Leader toggle, applied AFTER the snake distribution with minimal-disruption swaps):
  - ☑ Battle Rez per team — Druid / DK / Warlock *(default ON)*
  - ☑ Bloodlust per team — Shaman / Mage / Hunter / Evoker *(default ON)*
  - ☐ Balance melee vs ranged (class-based heuristic, refined by inspect-spec when available)
  - ☐ Mass Dispel per team — Priest
  - ☐ Decurse per team — Mage / Druid / Shaman
  - ☐ External CD healer per team — Paladin / Priest / Druid / Monk (filtered to HEALER role)
  - ☐ Soak immunity per team — Paladin / Mage / Hunter (Divine Shield / Ice Block / Aspect of the Turtle)
- **Manual locks** — pin a player on Team A or Team B before computing. Right-click a name in the Preview columns to open the lock menu, or use `/splitw lock <name> A|B|free`. The algorithm respects locks across all passes (snake distribution, size rebalance, constraint resolver, melee/ranged equaliser).
- **Drag-and-drop swap** — left-click a name in one team column, then left-click any player on the OTHER team to swap them. Both players are auto-locked so the swap persists across recomputes.
- **Movement indicator** — orange arrow next to a player whose team changed since the last Apply, so the RL spots recompute churn at a glance.
- **Named presets** — save the current constraints + locks + DPS source under a name; reload before a specific fight. UI on Réglages with save / load / delete buttons, or `/splitw preset save|load|delete <name>` / `list`.
- **Broadcast on Apply** — optionally auto-post the team rosters to chat (RAID / RAID_WARNING / PARTY / SAY) when a split is applied, so the raid sees who's on what team.
- **Per-player tooltips** on Preview team rows — hover a name to see class, role, DPS, HPS, manual weight, and lock status at a glance.
- **10-to-40 man support** — subgroups assigned dynamically (1 vs 2 / 1+2 vs 3+4 / 1+2+3 vs 4+5+6 / 1+2+3+4 vs 5+6+7+8)
- **Seven weight sources** — Blizzard damage meter (default), Automatic, Details!, Recount, Skada, Item Level (inspect), Manual sliders. Unavailable sources are greyed out and disabled in the dropdown.
- **Live source preview** — verify your damage meter is feeding data **before** computing a split; shows live DPS/HPS values for every roster member (or for all tracked actors when solo)
- **Before / after preview** — see each team's tank count, healer count, DPS count, total DPS score and total HPS score before applying. Per-player suffix (`[ilvl 432]` or `[245.6k]`) next to each name.
- **Permission-gated Apply** — only leader/assistant can mass-move. Swaps players when a group is full, checks that every move really happened, waits during combat, and lists anyone it could not move
- **Resizable options panel** — drag the bottom-right grip; size + position persisted account-wide and clamped to current screen at load
- **Tabbed options panel** with collapsible sections, per-section reset button, page-level scrolling, Escape-to-close
- **Broker support** — minimap button, addon menu (Retail, Forever), and broker bars such as Titan Panel or ChocolateBar showing the current split
- Built-in **test mode** (simulated 10-40 man roster) to preview the UI without a real raid
- **Multi-client** — a single zip installs on Retail 12.x, WoW Forever AND MoP Classic 5.5

## Installation

### Manual
1. Download the latest release from the [Releases page](https://github.com/Timikana/SplitWatch/releases)
2. Extract the `SplitWatch` folder into `World of Warcraft/_retail_/Interface/AddOns/` (`_forever_/Interface/AddOns/` for WoW Forever, `_classic_/Interface/AddOns/` for MoP Classic)
3. Restart WoW or `/reload`

## Slash commands

| Command | Description |
|---|---|
| `/splitw` | Open the options panel |
| `/splitw preview` | Compute the split and show the preview |
| `/splitw apply` | Apply the current split via `SetRaidSubgroup` (leader / assist only) |
| `/splitw test` | Toggle a simulated 20-man roster for UI testing |
| `/splitw lock <name> A\|B\|free` | Pin a player to a team (or release the lock) |
| `/splitw lock clear` | Remove every active lock |
| `/splitw preset save\|load\|delete <name>` | Manage named presets (constraints + locks + DPS source) |
| `/splitw preset list` | List saved presets |
| `/splitw dps` | Show what the DPS source returns (troubleshooting) |
| `/splitw reset` | Wipe all settings and reload the UI |

`/splitwatch` is available as an alias for `/splitw`.

## Configuration

Open with `/splitw`. Tabs:

- **Réglages (Setup)** — general toggles (minimap icon, confirm-before-apply, summary-on-apply, offer to recompute after combat, **broadcast on apply** with channel picker), DPS source picker with **live preview** + Item Level scanner button, permission status, **Presets** section (editbox + Save + scrollable list with Load / Delete per row)
- **Composition** — team-composition **Constraints** (5 toggles), **Active locks** viewer (lists pinned players with Free buttons + Clear all), per-player Manual weight sliders (1–100)
- **Aperçu (Preview)** — Compute / Apply / Toggle test buttons, source-used line, Before/After stats blocks, Team A / Team B columns with **right-click lock menu + hover tooltip** per row, vertical separator, warnings panel
- **À propos (About)** — logo + version + author, slash commands list, panel opacity slider, reset window position, full changelog

## How the split works

1. **Tanks** alternated 1→A, 2→B, 3→A … so each team has at least one
2. **Healers** sorted by HPS descending, snake-distributed (each healer goes to whichever team has the lower healing score so far)
3. **DPS** sorted by damage descending, snake-distributed the same way
4. **Size rebalance**: if |#A − #B| > 1, the weakest DPS migrates to the smaller team until the gap is ≤ 1
5. **Constraint pass**: for each enabled constraint, if one team lacks a matching class, swap the closest-score DPS pair to satisfy the rule, without breaking a rule already met. The melee/ranged equaliser swaps melee↔ranged DPS until counts differ by ≤ 1.

Apply then moves one player at a time: it re-reads the raid, moves a player into a group with room or swaps two players when the group is full, and waits for the server to confirm before the next move. During combat it pauses and resumes afterwards (Blizzard combat-locks these calls since patch 4.0.1).

On WoW Forever the Bloodlust rule is off, because there is no raid-wide Bloodlust there.

## Optional integrations

| Addon | What it provides |
|---|---|
| [Details!](https://www.curseforge.com/wow/addons/details) | Live DPS + HPS via `combat:GetActorList(1 / 2)` |
| [Recount](https://www.curseforge.com/wow/addons/recount) | DPS + HPS via `Recount.db2.combatants[name].Fights` |
| [Skada](https://www.curseforge.com/wow/addons/skada) | DPS + HPS via its own sets on older builds, via the Blizzard meter on current ones |
| Blizzard damage meter | DPS + HPS via `C_DamageMeter` — built-in, no third-party addon needed |
| Blizzard inspect API | Average item level via `NotifyInspect` + `C_PaperDollInfo.GetInspectItemLevel` — built-in, no third-party addon needed |

Players without data get the average of their role, scaled by their weight slider on the Composition tab (default value 50 / 100). With no data at all, the sliders alone are used.

## Localization

| Locale | Status |
|---|---|
| English (`enUS`) | ✓ Complete |
| French (`frFR`) | ✓ Complete |
| German / Spanish / Italian / Portuguese | ⌛ Placeholder |

Want to contribute another locale? Copy `Locales/frFR.lua`, change the `GetLocale()` check, translate the values, and open a PR.

## Bundled libraries

- [LibStub](https://www.wowace.com/projects/libstub)
- [CallbackHandler-1.0](https://www.wowace.com/projects/callbackhandler)
- [LibSharedMedia-3.0](https://www.wowace.com/projects/libsharedmedia-3-0)
- [LibDataBroker-1.1](https://github.com/tekkub/libdatabroker-1-1)
- [LibDBIcon-1.0](https://www.wowace.com/projects/libdbicon-1-0)

## Issues & feedback

Found a bug or want to suggest a feature? Open an issue on the [issue tracker](https://github.com/Timikana/SplitWatch/issues).

## License

[MIT](LICENSE) — feel free to fork, modify, and contribute back.

---

<div align="center">
  Made with ❤ for the WoW Midnight, Forever and Mists Classic community.
</div>
