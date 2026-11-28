-- Buff Master: pure rules (no WoW API calls), so they can be tested outside the game.
local _, ns = ...
ns = ns or {}

local L = {}
ns.Logic = L

-- Poor fit: is there a better buff for this class that you know and they lack?
--   better : list from Config.poorFit (or nil)
--   known  : { effect = true }, the buffs you can cast
--   others : { effect = true }, what they have from other players, or nil if unreadable
-- Your own blessing doesn't count as having it: this cast replaces it.
-- Returns the better effect, or nil.
function L.BetterBuff(better, known, others)
    if not (better and known and others) then return nil end
    for _, e in ipairs(better) do
        if known[e] and not others[e] then return e end
    end
    return nil
end

-- Should this cast be recorded, and how much of the full XP does it earn?
--   outcome  : from L.Outcome
--   before   : what was on them ({ rem, dur, ... }) or nil
--   spamMode : what to do with spam: "noxp", "full" (early casts then get full
--              XP too) or "ignore"
-- Fresh, on time and upgrade earn it all. Early earns the part of the buff that
-- was used up (25% left = 75%), nothing if the time left is unknown.
-- Inefficient (a poor fit) has a full share: only its XP is cut, by poorFitXP.
-- Returns record (bool), share (0 to 1)
function L.Decide(outcome, before, spamMode)
    if outcome == "fresh" or outcome == "ontime" or outcome == "upgrade"
        or outcome == "inefficient" then return true, 1 end
    if outcome == "wasted" then return true, 0 end
    if spamMode == "full" then return true, 1 end
    if outcome == "spam" then return spamMode ~= "ignore", 0 end
    local rem, dur = before and before.rem, before and before.dur
    if not (rem and dur and dur > 0) then return true, 0 end
    return true, math.max(0, math.min(1, 1 - rem / dur))
end

-- XP for a share of the full amount, rounded down (the epsilon keeps
-- 10 x 0.3 from landing on 2.999...).
function L.PartialXP(xp, share)
    return math.floor(xp * share + 1e-6)
end

-- Little enough time left that a refresh is efficient?
function L.NearExpiry(rem, dur, cfg)
    return rem <= math.min(cfg.onTime, cfg.onTimeMax * dur)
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

-- The detailed kind kept in the history and the "no XP" tallies.
function L.Kind(outcome, duplicate, replacedOther)
    if outcome == "wasted" then return "misfit" end
    if outcome == "ontime" then return "refresh" end
    if outcome == "fresh" or outcome == "upgrade" or outcome == "inefficient" then return outcome end
    if duplicate then return "duplicate" end
    if replacedOther then return "overwrite" end
    return outcome   -- "early" or "spam"
end

-- How a cast landed, for the Given page and for XP.
--   misfit  : mana buff on a class without mana
--   before  : what was on them: { rem, dur, rank, same } or nil if nothing.
--             `same` = the same buff; otherwise it's another of your own buffs
--             that this one replaces (Might -> Kings).
--   rank    : rank being cast (nil if unknown; upgrades then can't be told)
--   cfg     : Config.outcome
-- Returns "wasted", "fresh", "upgrade", "spam", "ontime" or "early".
function L.Outcome(misfit, before, rank, cfg)
    if misfit then return "wasted" end
    if not before then return "fresh" end
    if before.same and rank and before.rank and rank > before.rank then return "upgrade" end
    local rem, dur = before.rem, before.dur
    if not (rem and dur and dur > 0) then return "early" end   -- running, time unknown
    if dur - rem < cfg.spam then return "spam" end
    if L.NearExpiry(rem, dur, cfg) then
        return before.same and "ontime" or "fresh"
    end
    return "early"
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
--   ctx   : { known = {effect=true}, class, listKey, role, noMana, swimming, outcome = Config.outcome,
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
        return not L.NearExpiry(m.rem, m.dur, ctx.outcome)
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
