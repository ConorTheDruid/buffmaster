# Buff Master: stats window as an open tome

Handoff for implementing the redesigned stats window in `Stats.lua`. The visual reference is `stats-tome-mockup.html` in this folder. Open it in a browser and click the ribbons to switch tabs.

**Scope:** replace the window built in `Stats.lua` (currently `BasicFrameTemplateWithInset` with 4 buttons and a scrolling list). Keep the public API (`ns.OpenStats`, `ns.StatsRefresh`) and the saved-variable data model. Nothing else in the add-on needs to change, apart from the small data additions in section 6.

**Units:** every number in the mockup and in this doc is a 1× WoW UI unit, so it can be passed straight to `SetSize` / `SetPoint`. The mockup is displayed zoomed so it's readable. Icons in the mockup are labelled circles; use the real spell and class icons in-game. All numbers in the mockup are sample data.

---

## 1. Frame structure

```
BuffMasterStats (Frame, 720 x 420, strata HIGH, movable, clamped, in UISpecialFrames)
├─ ribbons[1..4]   Buttons, frame level BELOW the cover so they tuck behind it
├─ cover           leather cover texture (nine-slice), full frame
├─ pageL           344 x 400 at TOPLEFT (14, -10)
├─ pageR           344 x 400 at TOPLEFT (362, -10)
├─ spine           4 x 408 at TOPLEFT (358, -6)
├─ close           UIPanelCloseButton-style, 22 x 22, centred on the cover's TOPRIGHT corner
├─ contentL        304 wide at TOPLEFT (34, -26)   ← one child frame per tab
├─ contentR        304 wide at TOPLEFT (382, -30)  ← one child frame per tab
└─ folioL / folioR page numbers centred on each page, 378 below the frame's top
```

- Build all four tabs' content frames once (a left and a right child frame per tab) and show or hide them on tab change. There's no scroll frame: every page has a fixed layout with capped lists (see section 5).
- **Ribbons:** 62 wide, anchored TOPLEFT at (410 + (i-1)*70, -390). Height is 60, or 82 for the active tab. Label is centred 9 above the bottom (GameFontHighlightSmall in the body font, 10, colour #F5E6C0 with shadow). The ribbon tip is a notch in the texture. Use one white ribbon texture tinted with `SetVertexColor`.
- **Drag:** drag the window by the cover, and save its position like the tracker does.
- **Sounds:** play the page-turn sound on tab change and the spellbook open/close sounds on show/hide. Check the exact SOUNDKIT names in-game; `IG_ABILITY_PAGE_TURN`, `IG_SPELLBOOK_OPEN` and `IG_SPELLBOOK_CLOSE` are the likely ones.
- **Optional:** a 0.15 s Alpha fade on the content frames when switching tabs.

## 2. Textures to create

Put them in `Interface\AddOns\BuffMaster\media\` as power-of-two TGA (32-bit) or BLP, and crop with `SetTexCoord` where needed.

| Texture | Size (source) | Notes |
|---|---|---|
| `cover` | 256 × 256 nine-slice | Dark red leather #5A1F14, gold tooled inner line #C9A24A |
| `page_left`, `page_right` | 512 × 512, cropped to 344 × 400 | Parchment #F2E4C0 → #CDB07A at the edges, darker toward the spine |
| `ribbon` | 64 × 128 | White, with a notched tip; tinted per tab |
| `crest_bronze`, `crest_silver`, `crest_gold` | 64 × 128 (shown 62 × 72) | Heraldic shield. Crest letter: display font, 24 |
| `medallion_ring` | 64 × 64 | Circle ring, tinted with the item-quality colour |
| icon mask | — | `Interface\CharacterFrame\TempPortraitAlphaMask` (or your own) for round spell and class icons |
| `ornament` | 256 × 16 | Gilt rule that fades out at both ends; section title sits centred on top |
| podium blocks | solid colour + `SetGradient` | Gold #F0D27A→#A8781A, silver #D7D9DC→#8E9398, bronze #E0A070→#9A5A2A |

The "delight" strip doesn't need art: use a solid colour texture (gilt at 12% alpha) with a 1-unit gilt line above and below.

## 3. Fonts

| Role | Font | Used for |
|---|---|---|
| Display | `Fonts\MORPHEUS.TTF` (ships with the game) | Titles, section names, big numbers, rank name |
| Body | `Fonts\FRIZQT__.TTF` (GameFont*) | Names, row labels, ribbon labels |
| Hand | Bundle **IM Fell English** Regular + Italic (SIL Open Font License) in `media\fonts\` | Sentences, captions, chronicle, delight lines |

Create them with `CreateFont("BuffMasterTomeDisplay17")` and similar. Test the numbers in Morpheus early; if they read badly, use the body font for numbers. The mockup's display face is a stand-in (Cinzel Decorative).

| Token | Size | Font |
|---|---|---|
| Rank name | 19 | Display |
| Page title ("Blessings bestowed") | 16 | Display |
| Hero number (Received 173) | 30 | Display |
| Big stat | 17 (14 in the 5-up row, 15 in By caster) | Display |
| Section title / ornament label | 11 | Display, colour rubric |
| Row label | 12 | Body |
| Sentence / chronicle | 12 | Hand |
| Caption / lbl | 10 | Hand |
| Delight strip | 11 italic | Hand |

On parchment, text uses ink colours with **no shadow** (`SetShadowOffset(0,0)`).

## 4. Colour tokens (floats for Lua)

| Token | Hex | Float |
|---|---|---|
| ink | #3D240A | .24 .14 .04 |
| ink-light | #73522A | .45 .32 .16 |
| ink-faint | #9A7A4A | .60 .48 .29 |
| rubric (section titles) | #8A1E12 | .54 .12 .07 |
| gilt | #A8781A | .66 .47 .10 |
| mana ink | #2A4E8A | .16 .31 .54 |
| gain ink (+XP) | #1A6E1A | .10 .43 .10 |
| thanks ink | #A0306A | .63 .19 .42 |
| ribbon Summary / Given / Received / Classes | #8A1E12 / #2A4E8A / #2F6A2A / #6A3F9A | |
| level bar ink: rare / uncommon / common | #0060C0 / #178A00 / #73522A | Darker than the item colours so they read on parchment |

Medallion rings keep the normal item-quality colours (the tier table in `UI.lua`). Class circles use `RAID_CLASS_COLORS`, but class **names** stay in ink, because class colours are unreadable on parchment.

## 5. Page contents and data sources

Field names refer to `BuffMasterCharDB` (`db`) and `ns.Config` (`C`).

### Summary (folios i / ii)

**Left page:**
- Crest for the current rank, from `L.RankFor(db.xp, C.ranks)`, showing the rank's first letter.
- "The deeds of <UnitName('player')>,", "<Rank> Buff Master", and "<xp> renown · <next> at <nextXP>".
- Rank bar: 6 tall, gilt fill. Below it, the rank names spread out (Bronze / Silver / Gold).
- **Of mana spent:** `db.manaSpent`, the mana tier from `C.manaRanks`, the potion count `floor(manaSpent / C.manaPotion.mana)`, and the next tier.
- **Chronicle:** the latest 5 of `db.history`, worded as in section 6.4.

**Right page:**
- **Blessings:** top 4 effects by count. Each medallion is 40 with a level badge (from `L.BuffLevel(db.buffXP[e])`), with the name and "N given".
- **Deeds:** a 3 × 2 grid: `total`, `strangerCount`, `swimRescues`, `smartPicks`, `peerCount`, `counted`.
- **Gratitude:** "Thanked <thanksReceived> times." plus the sentence from section 6.5.

### Given (iii / iv)

**Left page:**
- "Blessings bestowed": rows for the top 5 effects. Each row has a 34 icon, the full spell name, "Level n", a 4-tall progress bar to the next level, and "N given · mana · into / need to level n+1".
- Delight strip: total buff time given (section 6.1).

**Right page:**
- **Those aided:** a 2 × 2 grid from `db.byTier` × `C.xp`: the count, "<xp> renown each", the label, and a bar scaled to the largest tier. Labels:

  | Tier | Label |
  |---|---|
  | stranger | Strangers on the road |
  | guild | Guildmates |
  | party | Companions afield |
  | instance | Companions in the depths |

  Under the grid: "<strangerCount> of the strangers were different people."
- **Honest work:** 5 numbers: refreshes ("renewed in time"), spam ("too soon"), overwrites ("overwritten"), duplicates ("already blessed") and misfits. For the misfits label, use "Wisdom on a warrior" when the player is a paladin, otherwise "wasted on the manaless".
- Delight strip: `db.manaWasted` expressed in potions. Hide the strip if it's 0.

### Received (v / vi)

**Left page:**
- "Kindness returned": hero number `db.gotTotal`.
- **Your patrons:** top 4 of `db.gotFrom` by `total`. Each row has a class circle (28), the name, the class in lower case, the total, and the per-effect breakdown from `p.byEffect`.
- Delight strip: buff time from the top patron (section 6.2).

**Right page:**
- **Blessings received:** top 4 of `db.gotByEffect` as medallions with no level badge and a gilt ring.
- **By caster:** top 4 of `db.gotByClass`, each with a class circle (24), the count and the plural class name.
- Delight strip: the top received effect turned into hours (section 6.2).
- Footnote: "Counted when the game can name the caster: your target, group, mouseover or nameplates."

### Classes (vii / viii)

**Left page:**
- "Whom you serve": top 5 of `db.byClass`. Each row has a class circle, the plural name, the count, a bar, and "thanked you T of O times · they buffed you G" (from `db.thanksByClass` and `db.gotByClass`).

**Right page:**
- **Gratitude:** a podium of the top 3 classes by `thanks / opps` with `opps >= 3`. Order is 2nd / 1st / 3rd; block heights 34 / 48 / 24; circles 30 / 36 / 28.
- Delight strip: about the least grateful class (section 6.3).
- **Debts of kindness:** sentence from section 6.5.
- Footnote: "Classes need 3 blessings before they are ranked."

### Empty states

Every section needs one line of text for when it has no data, in the hand font and ink-light, for example:

- "No blessings given yet. The road is full of strangers."
- "No one has buffed you yet."
- "Needs at least 3 blessings on a class to rank it."

Hide a delight strip whenever its condition isn't met.

## 6. New derived data

### 6.1 Buff time given

Add `db.buffSeconds`, incremented in Core's record step by `def.duration` (from `C.buffs`) for every recorded buff. For existing saves, backfill once from `db.bySpell` × the duration found with `ns.LookupBuff(spellName)`. Format as "X hours and Y minutes". Pick the comparison by size:

| Total | Phrase |
|---|---|
| < 1 h | hide the strip |
| 1–20 h | (no comparison) |
| 20–30 h | "nearly a full day" |
| > 30 h | "<n> full days" |

### 6.2 Buff time received

For a patron: Σ `p.byEffect[e]` × that effect's single-target duration. For the received medallions: `db.gotByEffect[e]` × duration. Mockup lines: "<Name> alone has kept you fortified for N hours." and "N Fortitudes means H hours of extra stamina." The second line is only for Fortitude; give other effects their own phrases (Mark of the Wild "well armoured", Intellect "a deeper well of mana") or skip the strip.

### 6.3 Delight lines: data-driven, with conditions

Keep them in a table in `Config.lua` so they're easy to add to:

```lua
C.delights = {
  given_time   = { min = 3600,  text = "All told, %s of blessings. %s" },
  given_wasted = { min = 1,     text = "%s mana spent for no renown. That's %s, poured on the ground." },
  recv_patron  = { min = 3600,  text = "%s alone has kept you fortified for %d hours. Perhaps a thank-you is in order." },
  recv_effect  = { min = 10,    text = "%d Fortitudes means %d hours of extra stamina. You have been very hard to kill." },
  class_rogue  = { class = "ROGUE", minGiven = 10, maxRate = 0.1,
                   text = "Rogues have taken %d of your blessings and thanked you %s. They are, after all, rogues." },
  class_least  = { text = "%s have taken %d of your blessings and thanked you %s." }, -- fallback when the least grateful isn't rogues
}
```

Potion wording: under 1 → "half a potion", 1 → "a <potion>", 1.3–1.7 → "a <potion> and a half", otherwise "N <potion>s". Count wording: 1 → "once", 2 → "twice", otherwise "N times".

### 6.4 Chronicle wording (from `db.history[i].kind`)

| kind | Sentence |
|---|---|
| fresh / refresh with xp > 0 | "Blessed **<target>** with <label>. +xp" (gain ink) |
| spam | "<label> on <target> again, too soon." (ink-faint) |
| overwrite | "Replaced <target>'s blessing." |
| duplicate | "<target> already had <label>." |
| misfit | "<label> on a <class>, wasted." |

Time is `date("%H:%M", t)` in ink-faint, 34 wide. Thank-you events aren't in `db.history` today. Optionally add history entries with `kind = "thanked"` from Comm.lua, worded "**<name>** thanked you. +5" in thanks ink. If you do, make sure all buff counts and XP totals skip them.

### 6.5 Sentences

- **Gratitude (Summary):** the most and least grateful classes with `opps >= 3`: "The <most> remember you best; the <least> rarely look back." Use a single-class version if only one class qualifies, and hide the sentence if none do.
- **Debts (Classes):** for the top 3 classes by given + received:
  - received ≥ 1.5 × given → "<Class> have blessed you R times; you've blessed them G."
  - within 25% of each other → "<Class> are nearly square, R to G."
  - received == 0 and given ≥ 10 → "<Class> owe you everything."

  Join with spaces and show at most 3.
- **Class plurals:** use a small lookup table (Warriors, Mages, Priests, …), not string concatenation.

## 7. Behaviour checklist

- [ ] `/buffmaster stats`, Shift-click on the tracker, and the Settings button all toggle the tome; Escape closes it.
- [ ] Ribbons switch tabs; the active ribbon is 82 tall and the others 60; the folio numbers update.
- [ ] `ns.StatsRefresh()` re-fills only the visible tab (it's called after every recorded buff).
- [ ] Every list is capped (4 medallions, 5 rows, 4 patrons, 4 casters, 5 classes, 3 podium places). No scrolling.
- [ ] Long names are truncated with `SetWordWrap(false)` and a right anchor; nothing overflows a page.
- [ ] Empty states show on a fresh character.
- [ ] Builds without a Lua error if a custom texture fails to load (fall back to `SetColorTexture`, as `AddClassicSkin` does).
- [ ] The Modern/Classic style setting is **ignored by the tome for now** (it's always the fantasy look). Open question for later.

## 8. Not in scope

The tracker, toasts, settings window and all tracking logic stay as they are.
