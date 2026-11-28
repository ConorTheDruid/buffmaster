# Buff Master: ideas for later

Improvements we've talked about but haven't built. Newest first.

## Proportional refresh value (2026-11-28) - BUILT

Built as the "Early" outcome: XP, buff time and wasted mana all scale with the
time left (`L.Decide`). Still open: correcting the durations in Config.

**Idea:** a refresh should be worth only the buff time it actually adds.
Refreshing a 60-minute buff that has 30 minutes left adds 30 minutes, so it
should earn half the XP, add 30 minutes of buff time and count half its mana
as wasted.

**Confirmed in-game:** this client gives add-ons the duration and time left
for buffs cast by *other* players, not just your own. The caster comes back
as nil (unnamed), which doesn't matter here. Test output on a target:

```
Campfire Nearby      ?  0     -1419178   (permanent aura: duration 0, ignore)
Power Word: Fortitude ? 3600  3235       (60 min, ~54 min left)
Might of Stormwind   ?  3600  3088
```

Test command:

```
/run for i=1,40 do local a=C_UnitAuras.GetAuraDataByIndex("target",i,"HELPFUL") if not a then break end print(a.name, a.sourceUnit or "?", a.duration, a.expirationTime and (a.expirationTime-GetTime())) end
```

**Proposed rules:**
- Value `f = 1 - timeLeft / duration`, taken from the pre-cast buff snapshot
  (`ScanUnit` in Core.lua). Use it for your own buff and for the same effect
  from another caster.
- `f >= 0.9`: full value (refresh near expiry is clean).
- `f < 0.1`: "too soon", no XP (same as today).
- In between: XP x f, buff time given x f, mana x (1 - f) counted as wasted.
- Topping up someone else's buff stops being "already had it" (no XP) and
  follows the same scale.
- Replaces the fixed "5 minutes or less" rule (`C.outcome`, `L.NearExpiry`).
- Still counts as one buff given; only XP, buff time and wasted mana scale.
- No readable time (out of range, the game can't identify the target as a
  unit, or combat hides aura data): fall back to the current rules.
- Ignore duration-0 (permanent) auras.

**Side benefit:** real durations fix wrong ones in Config. The game reported
Fortitude as 3600s, but Config has 1800 for single-target Power Word: Fortitude.

**Touches:** `ScanUnit` (store `rem`/`dur` for others' auras, not just `true`),
`JudgeCast` / `L.Outcome` / `L.Decide`, `Record` (XP and buff time), `SpendMana`
(partial waste), and the "How they landed" table on the Given page.
