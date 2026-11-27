-- Buff Master: pure rules (no WoW API calls), so they can be tested outside the game.
local _, ns = ...
ns = ns or {}

local L = {}
ns.Logic = L

-- Decide how a cast should be treated.
--   last      : previous record for this target + family, { t = time, d = duration, s = spell } or nil
--   now       : current time (seconds)
--   subevent  : "SPELL_AURA_APPLIED" or "SPELL_AURA_REFRESH"
--   window    : refresh window fraction (e.g. 0.20)
--   spell     : name of the spell being cast now (optional)
-- Returns kind, remaining
--   "fresh"        target had no buff of this family from you
--   "refresh"      refresh near expiry (earns XP)
--   "refresh_unknown" combat log says refresh but we have no record (earns XP)
--   "spam"         refresh with plenty of time left
--   "overwrite"    a different buff of the same family replaced one with plenty of time left
function L.Classify(last, now, subevent, window, spell)
    local remaining
    if last then
        remaining = last.d - (now - last.t)
        if remaining <= 0 then remaining = nil end
    end

    if remaining == nil then
        if subevent == "SPELL_AURA_REFRESH" then
            return "refresh_unknown", nil
        end
        return "fresh", nil
    end

    if remaining < window * last.d then
        return "refresh", remaining
    end
    if spell and last.s and last.s ~= spell then
        return "overwrite", remaining
    end
    return "spam", remaining
end

-- Should this cast be recorded, and does it earn XP?
-- Overwrites follow the same spam mode as spam refreshes.
-- Misfits (mana buff on a no-mana class) and duplicates (target already has this
-- effect from someone else) are always recorded and never earn XP.
-- Returns record (bool), earnsXP (bool)
function L.Decide(kind, spamMode)
    if kind == "misfit" or kind == "duplicate" then return true, false end
    if kind ~= "spam" and kind ~= "overwrite" then return true, true end
    if spamMode == "full" then return true, true end
    if spamMode == "ignore" then return false, false end
    return true, false -- "noxp"
end

-- Target tier from group/instance/guild facts.
function L.Tier(inGroup, inInstance, inGuild)
    if inGroup then
        return inInstance and "instance" or "party"
    end
    if inGuild then return "guild" end
    return "stranger"
end

-- What the target's current buffs say about this cast.
--   def  : the buff being cast ({ family, effect })
--   snap : { mine = { family -> { rem, dur, s } }, others = { effect -> true },
--            othersFamily = { family -> true } } or nil if buffs couldn't be read
-- Returns duplicate (bool), smart (bool), mine (record or nil), known (bool)
function L.AuraVerdict(def, snap)
    if not snap then return false, false, nil, false end
    local effect = def.effect or def.family
    local duplicate = snap.others[effect] and true or false
    -- Smart pick: they already carry someone else's buff from this family
    -- (another paladin's Kings) and you give a different effect they lack.
    local smart = not duplicate and def.effect ~= nil
        and snap.othersFamily[def.family] and true or false
    return duplicate, smart, snap.mine[def.family], true
end

-- Final kind for a cast, most important rule first.
function L.Judge(classifyKind, misfit, duplicate)
    if misfit then return "misfit" end
    if duplicate then return "duplicate" end
    return classifyKind
end

-- Buff level for an XP amount. Level n -> n+1 needs base * n XP.
-- Returns level, xpIntoLevel, xpForNextLevel
function L.BuffLevel(xp, base)
    local level, need = 1, base
    while xp >= need do
        xp = xp - need
        level = level + 1
        need = base * level
    end
    return level, xp, need
end

-- Pick a buff to suggest for a target.
--   rules : Config.suggest
--   ctx   : { known = {effect=true}, class, listKey, role, noMana, swimming, window,
--             others = {effect=true} or nil, mine = {family={rem,dur,effect}} or nil,
--             effectFamily = {effect=family}, manaOnly = {effect=true} }
-- Returns effect (or nil), reason ("missing" | "refresh" | "smart"), skipped
--   skipped = list of { effect, by = "other" | "you" }: higher-priority buffs the
--   target already has, in priority order.
function L.Suggest(rules, ctx)
    local skipped = {}
    local function mineFor(fam) return ctx.mine and ctx.mine[fam] end
    local function fresh(fam)
        local m = mineFor(fam)
        if not m then return false end
        if not (m.rem and m.dur and m.dur > 0) then return true end  -- no expiry: treat as fine
        return m.rem >= ctx.window * m.dur
    end
    local function has(e) return ctx.others and ctx.others[e] end
    local function fits(e) return ctx.known[e] and not (ctx.manaOnly[e] and ctx.noMana) end

    -- Blessings: one per paladin per target.
    local list = (ctx.role and rules.blessing[ctx.role]) or rules.blessing[ctx.listKey or ctx.class]
    if list then
        local myBlessing = mineFor("blessing")
        if fresh("blessing") then
            -- Your blessing is on them and has time left: nothing to do here.
            skipped[#skipped + 1] = { effect = myBlessing.effect, by = "you" }
        else
            local othersBlessing = false
            for _, e in ipairs(list) do if has(e) then othersBlessing = true end end
            for _, e in ipairs(list) do
                if fits(e) then
                    if has(e) then
                        skipped[#skipped + 1] = { effect = e, by = "other" }
                    else
                        local reason = myBlessing and "refresh" or (othersBlessing and "smart" or "missing")
                        return e, reason, skipped
                    end
                end
            end
        end
    end

    for _, rule in ipairs(rules.stacking) do
        local e = rule.effect
        local fam = ctx.effectFamily[e] or e
        local who = not (rule.classes or rule.roles)
            or (rule.classes and rule.classes[ctx.class])
            or (rule.roles and ctx.role and rule.roles[ctx.role])
        if fits(e) and who and (not rule.swim or ctx.swimming) then
            if has(e) then
                skipped[#skipped + 1] = { effect = e, by = "other" }
            elseif fresh(fam) then
                skipped[#skipped + 1] = { effect = e, by = "you" }
            else
                return e, mineFor(fam) and "refresh" or "missing", skipped
            end
        end
    end
    return nil, nil, skipped
end

-- Rank for a total XP amount. Returns rankIndex, rank, nextRank (or nil at max).
function L.RankFor(xp, ranks)
    local idx = 1
    for i, r in ipairs(ranks) do
        if xp >= r.xp then idx = i end
    end
    return idx, ranks[idx], ranks[idx + 1]
end

return L
