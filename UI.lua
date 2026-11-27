-- Buff Master: small tracker window (rank, XP bar, counts, last buff).
local ADDON, ns = ...
local C, L = ns.Config, ns.Logic

local UI = {}
ns.UI = UI

local WIDTH, HEIGHT = 210, 86
local GOLD = { 1, 0.82, 0 }
local TIER_SHORT = { stranger = "stranger", guild = "guild", party = "party", instance = "instance" }

local frame, rankText, xpText, bar, countText, lastText, manaBar, manaText
local rows = {}          -- buff level rows, created as needed
local ROW_H, LIST_TOP = 30, HEIGHT + 6

local function Opts()
    local s = BuffMasterDB.settings
    s.ui = s.ui or {}
    local o = s.ui
    if o.shown == nil then o.shown = true end
    if o.locked == nil then o.locked = false end
    if o.expanded == nil then o.expanded = false end
    o.style = o.style or "modern"
    o.point = o.point or "CENTER"
    o.x = o.x or 0
    o.y = o.y or -150
    return o
end

local function SetColor(tex, r, g, b, a)
    if tex.SetColorTexture then tex:SetColorTexture(r, g, b, a) else tex:SetTexture(r, g, b, a) end
end

---------------------------------------------------------------------------
-- Styles: "modern" (dark, slick) and "classic" (parchment, like the spellbook
-- and quest log, built from the game's own textures).
---------------------------------------------------------------------------
local INK       = { 0.24, 0.14, 0.04 }   -- dark brown text on parchment
local INK_LIGHT = { 0.45, 0.32, 0.14 }   -- subtext ("Rank 3" style)
local PARCHMENT = "Interface\\Spellbook\\Spellbook-Page-1"
local BORDER    = "Interface\\DialogFrame\\UI-DialogBox-Border"
local SLOT      = "Interface\\Buttons\\UI-Quickslot2"

local function Classic() return Opts().style == "classic" end

-- Text: ink on parchment (no shadow), or the given colour with a shadow.
local function Ink(fs, light, r, g, b)
    if Classic() then
        local c = light and INK_LIGHT or INK
        fs:SetTextColor(c[1], c[2], c[3])
        fs:SetShadowOffset(0, 0)
    else
        fs:SetTextColor(r, g, b)
        fs:SetShadowOffset(1, -1)
    end
end

-- Parchment texture + dialog border for a frame; shown only in classic style.
local function AddClassicSkin(f)
    local parch = f:CreateTexture(nil, "BACKGROUND", nil, -1)
    parch:SetPoint("TOPLEFT", 4, -4)
    parch:SetPoint("BOTTOMRIGHT", -4, 4)
    if parch:SetTexture(PARCHMENT) == false then
        SetColor(parch, 0.86, 0.76, 0.56, 1)   -- texture missing: plain parchment colour
    else
        parch:SetTexCoord(0.08, 0.62, 0.12, 0.42)
    end
    local border = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
    border:SetAllPoints()
    border:SetFrameLevel(f:GetFrameLevel())
    if border.SetBackdrop then
        border:SetBackdrop({ edgeFile = BORDER, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 } })
    end
    return parch, border
end

local function ShowTooltip(self)
    local db = BuffMasterCharDB
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Buff Master", GOLD[1], GOLD[2], GOLD[3])
    GameTooltip:AddDoubleLine("Buffs given", db.total, 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("Earned XP", db.counted, 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("Spam / overwrites", (db.spam or 0) .. " / " .. (db.overwrites or 0), 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("Refreshes", db.refreshes, 1, 1, 1, 1, 1, 1)
    if (db.swimRescues or 0) > 0 then
        GameTooltip:AddDoubleLine("Water rescues", db.swimRescues, 0.4, 0.8, 1, 1, 1, 1)
    end
    GameTooltip:AddLine(" ")
    for _, t in ipairs({ "stranger", "guild", "party", "instance" }) do
        GameTooltip:AddDoubleLine("  " .. TIER_SHORT[t], db.byTier[t] or 0, 0.8, 0.8, 0.8, 1, 1, 1)
    end
    GameTooltip:AddDoubleLine("  unique strangers", db.strangerCount, 0.8, 0.8, 0.8, 1, 1, 1)

    -- Top buff and top class.
    local function top(t)
        local bestK, bestN = nil, 0
        for k, n in pairs(t or {}) do if n > bestN then bestK, bestN = k, n end end
        return bestK, bestN
    end
    local spell, sn = top(db.bySpell)
    local class, cn = top(db.byClass)
    if spell or class then GameTooltip:AddLine(" ") end
    if spell then GameTooltip:AddDoubleLine("Top buff", ("%s (%d)"):format(spell, sn), 1, 1, 1, 1, 1, 1) end
    if class then
        local label = (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class]) or class
        local col = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
        GameTooltip:AddDoubleLine("Top class", ("%s (%d)"):format(label, cn), 1, 1, 1,
            col and col.r or 1, col and col.g or 1, col and col.b or 1)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Smart picks", db.smartPicks or 0, 0.4, 1, 0.4, 1, 1, 1)
    GameTooltip:AddDoubleLine("Thanks received", db.thanksReceived or 0, 1, 0.5, 0.8, 1, 1, 1)
    if (db.manaSpent or 0) > 0 then
        local commas = ns.Commas or tostring
        local _, tier, nextTier = L.RankFor(db.manaSpent, C.manaRanks)
        GameTooltip:AddDoubleLine("Mana tier", tier.name, 0.3, 0.6, 1, 0.3, 0.6, 1)
        if nextTier then
            GameTooltip:AddDoubleLine("  next: " .. nextTier.name,
                commas(nextTier.xp - db.manaSpent) .. " to go", 0.6, 0.6, 0.6, 0.8, 0.8, 0.8)
        end
        GameTooltip:AddDoubleLine("Mana spent", commas(db.manaSpent), 0.3, 0.6, 1, 1, 1, 1)
        GameTooltip:AddDoubleLine("  that's about", ("%d %s"):format(
            math.floor(db.manaSpent / C.manaPotion.mana), C.manaPotion.name), 0.6, 0.6, 0.6, 0.8, 0.8, 0.8)
        GameTooltip:AddDoubleLine("  wasted (no XP)", commas(db.manaWasted or 0), 0.6, 0.6, 0.6, 1, 0.6, 0.2)
    end
    if (db.peerCount or 0) > 0 then
        GameTooltip:AddDoubleLine("Buff Masters met", db.peerCount, 0.4, 0.8, 1, 1, 1, 1)
    end
    GameTooltip:AddDoubleLine("Duplicates / misfits", (db.duplicates or 0) .. " / " .. (db.misfits or 0),
        1, 0.6, 0.2, 1, 1, 1)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(Opts().expanded and "Click to hide buff levels." or "Click to show buff levels.",
        0.6, 0.6, 0.6)
    GameTooltip:AddLine("Shift-click for the stats window.", 0.6, 0.6, 0.6)
    GameTooltip:AddLine("Right-click for settings.", 0.6, 0.6, 0.6)
    GameTooltip:AddLine(Opts().locked and "Locked. /buffmaster lock to move."
        or "Drag to move. /buffmaster lock to lock.", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local function Build()
    local o = Opts()
    frame = CreateFrame("Frame", "BuffMasterFrame", UIParent)
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetPoint(o.point, UIParent, o.point, o.x, o.y)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        if not Opts().locked then self.dragging = true; self:StartMoving() end
    end)
    frame:SetScript("OnMouseUp", function(self, button)
        if self.dragging then self.dragging = false return end
        if button == "RightButton" then
            if ns.OpenSettings then ns.OpenSettings() end
            return
        end
        if button == "LeftButton" and IsShiftKeyDown() then
            if ns.OpenStats then ns.OpenStats() end
            return
        end
        if button == "LeftButton" then
            local opts = Opts()
            opts.expanded = not opts.expanded
            UI.Update()
            if GameTooltip:IsOwned(self) then ShowTooltip(self) end
        end
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        -- `dragging` is cleared in OnMouseUp, so ending a drag never counts as a click.
        local point, _, _, x, y = self:GetPoint()
        local opts = Opts()
        opts.point, opts.x, opts.y = point, x, y
    end)
    frame:SetScript("OnEnter", ShowTooltip)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    SetColor(bg, 0, 0, 0, 0.65)

    local edge = frame:CreateTexture(nil, "BORDER")
    edge:SetPoint("TOPLEFT"); edge:SetPoint("TOPRIGHT"); edge:SetHeight(1)
    SetColor(edge, GOLD[1], GOLD[2], GOLD[3], 0.6)

    local parch, border = AddClassicSkin(frame)
    frame.skin = { bg = bg, edge = edge, parch = parch, border = border }

    rankText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    rankText:SetPoint("TOPLEFT", 8, -7)

    xpText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    xpText:SetPoint("TOPRIGHT", -8, -9)

    bar = CreateFrame("StatusBar", nil, frame)
    bar:SetPoint("TOPLEFT", 8, -26)
    bar:SetPoint("TOPRIGHT", -8, -26)
    bar:SetHeight(9)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetStatusBarColor(GOLD[1], GOLD[2], GOLD[3])
    local barBg = bar:CreateTexture(nil, "BACKGROUND")
    barBg:SetAllPoints()
    SetColor(barBg, 1, 1, 1, 0.12)
    bar.bg = barBg

    countText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    -- Thin mana bar under the XP bar, tier name written on it.
    manaBar = CreateFrame("StatusBar", nil, frame)
    manaBar:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -3)
    manaBar:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -3)
    manaBar:SetHeight(9)
    manaBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    manaBar:SetStatusBarColor(0.25, 0.55, 1)
    local manaBg = manaBar:CreateTexture(nil, "BACKGROUND")
    manaBg:SetAllPoints()
    SetColor(manaBg, 0.3, 0.5, 1, 0.15)
    manaBar.bg = manaBg
    manaText = manaBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    manaText:SetPoint("CENTER", 0, 0)
    manaText:SetScale(0.8)

    countText:SetPoint("TOPLEFT", manaBar, "BOTTOMLEFT", 0, -5)

    lastText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    lastText:SetPoint("TOPLEFT", countText, "BOTTOMLEFT", 0, -3)
    lastText:SetPoint("RIGHT", frame, "RIGHT", -8, 0)
    lastText:SetJustifyH("LEFT")
    lastText:SetWordWrap(false)
end

-- Level tiers, coloured like item quality. First match from the top wins.
local TIERS = {
    { lv = 20, r = 1.00, g = 0.50, b = 0.00 },  -- legendary orange
    { lv = 15, r = 0.64, g = 0.21, b = 0.93 },  -- epic purple
    { lv = 10, r = 0.00, g = 0.44, b = 0.87 },  -- rare blue
    { lv = 5,  r = 0.12, g = 1.00, b = 0.00 },  -- uncommon green
    { lv = 1,  r = 0.85, g = 0.85, b = 0.85 },  -- common white
}
local function TierColor(lv)
    for _, t in ipairs(TIERS) do
        if lv >= t.lv then return t.r, t.g, t.b end
    end
    return 1, 1, 1
end

local ICON = 24

local function GetRow(i)
    if rows[i] then return rows[i] end
    local r = CreateFrame("Frame", nil, frame)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", 8, -(LIST_TOP + (i - 1) * ROW_H))
    r:SetPoint("RIGHT", frame, "RIGHT", -8, 0)

    -- Icon with a 1px border in the level's colour.
    r.border = r:CreateTexture(nil, "BORDER")
    r.border:SetSize(ICON + 2, ICON + 2)
    r.border:SetPoint("LEFT")

    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ICON, ICON)
    r.icon:SetPoint("CENTER", r.border, "CENTER")

    -- Classic style: icon sits in an action-button slot, like the spellbook.
    r.slot = r:CreateTexture(nil, "OVERLAY", nil, -1)
    r.slot:SetTexture(SLOT)
    r.slot:SetSize(ICON * 1.75, ICON * 1.75)
    r.slot:SetPoint("CENTER", r.icon, "CENTER", 0, 0)
    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    -- Level number on the icon, like a stack count.
    r.badge = r:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    r.badge:SetPoint("BOTTOMRIGHT", r.icon, "BOTTOMRIGHT", 2, -1)

    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.name:SetPoint("TOPLEFT", r.border, "TOPRIGHT", 6, 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)

    r.level = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    r.level:SetPoint("TOPRIGHT", r, "TOPRIGHT", 0, 0)
    r.level:SetJustifyH("RIGHT")
    r.name:SetPoint("RIGHT", r.level, "LEFT", -4, 0)

    r.bar = CreateFrame("StatusBar", nil, r)
    r.bar:SetPoint("BOTTOMLEFT", r.border, "BOTTOMRIGHT", 6, 0)
    r.bar:SetPoint("RIGHT")
    r.bar:SetHeight(11)
    r.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    local bg = r.bar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    SetColor(bg, 1, 1, 1, 0.12)
    r.bar.bg = bg

    r.barText = r.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.barText:SetPoint("CENTER", r.bar, "CENTER", 0, 0)
    r.barText:SetScale(0.85)

    r:EnableMouse(true)
    r:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(self.label or "?", TierColor(self.lv or 1))
        GameTooltip:AddLine(("Level %d  -  %d / %d XP to next level"):format(
            self.lv or 1, self.into or 0, self.need or 0), 1, 1, 1)
        GameTooltip:AddLine(("%d XP earned in total"):format(self.xp or 0), 0.8, 0.8, 0.8)
        local mana = BuffMasterCharDB.manaByEffect and BuffMasterCharDB.manaByEffect[self.effect]
        if mana and mana > 0 then
            GameTooltip:AddLine(("%s mana spent"):format((ns.Commas or tostring)(mana)), 0.3, 0.6, 1)
        end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- Clicking a row collapses the list too.
    r:SetScript("OnMouseUp", function(_, button)
        local handler = frame:GetScript("OnMouseUp")
        if handler then handler(frame, button) end
    end)
    rows[i] = r
    return r
end

local emptyText

local function UpdateRows()
    local db = BuffMasterCharDB
    local expanded = Opts().expanded
    local list = {}
    if expanded then
        for effect, xp in pairs(db.buffXP or {}) do
            if xp > 0 then list[#list + 1] = { effect = effect, xp = xp } end
        end
        table.sort(list, function(a, b) return a.xp > b.xp end)
    end
    local info = ns.EffectInfo or {}
    for i, e in ipairs(list) do
        local r = GetRow(i)
        local inf = info[e.effect] or {}
        local lv, into, need = L.BuffLevel(e.xp, inf.levelBase or C.buffLevelBase)
        local cr, cg, cb = TierColor(lv)
        r.label, r.lv, r.into, r.need, r.xp = inf.label or e.effect, lv, into, need, e.xp
        r.effect = e.effect
        r.icon:SetTexture(inf.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
        SetColor(r.border, cr, cg, cb, 0.9)
        r.badge:SetText(lv)
        r.name:SetText(r.label)
        local classic = Classic()
        r.level:SetText(classic and ("Level " .. lv) or ("Lv " .. lv))
        Ink(r.name, false, 1, 1, 1)
        Ink(r.level, true, cr, cg, cb)
        r.border:SetShown(not classic)
        r.slot:SetShown(classic)
        if classic then SetColor(r.bar.bg, 0, 0, 0, 0.35) else SetColor(r.bar.bg, 1, 1, 1, 0.12) end
        r.bar:SetStatusBarColor(cr, cg, cb)
        r.bar:SetMinMaxValues(0, need)
        r.bar:SetValue(into)
        r.barText:SetText(("%d / %d"):format(into, need))
        r:Show()
    end
    for i = #list + 1, #rows do rows[i]:Hide() end

    -- Expanded with nothing levelled yet: show a hint instead of an empty box.
    if not emptyText then
        emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        emptyText:SetPoint("TOPLEFT", 8, -LIST_TOP)
        emptyText:SetText("Buff levels show up here once a buff earns XP.")
    end
    Ink(emptyText, true, 0.5, 0.5, 0.5)
    local showEmpty = expanded and #list == 0
    emptyText:SetShown(showEmpty)

    local h = HEIGHT
    if expanded then
        h = showEmpty and (LIST_TOP + 18) or (LIST_TOP + #list * ROW_H + 2)
    end
    frame:SetHeight(h)
    return #list
end

local function ApplyWindowStyle()
    local classic = Classic()
    local sk = frame.skin
    sk.bg:SetShown(not classic)
    sk.edge:SetShown(not classic)
    sk.parch:SetShown(classic)
    sk.border:SetShown(classic)
    Ink(rankText, false, GOLD[1], GOLD[2], GOLD[3])
    Ink(xpText, true, 1, 1, 1)
    Ink(countText, false, 1, 1, 1)
    Ink(lastText, true, 0.5, 0.5, 0.5)
    if classic then
        SetColor(bar.bg, 0, 0, 0, 0.4)
        SetColor(manaBar.bg, 0, 0, 0.2, 0.4)
    else
        SetColor(bar.bg, 1, 1, 1, 0.12)
        SetColor(manaBar.bg, 0.3, 0.5, 1, 0.15)
    end
end

function UI.Update()
    if not frame then return end
    ApplyWindowStyle()
    local db = BuffMasterCharDB
    local _, rank, nextRank = L.RankFor(db.xp, C.ranks)

    rankText:SetText(rank.name)
    if nextRank then
        local span = nextRank.xp - rank.xp
        bar:SetMinMaxValues(0, span)
        bar:SetValue(db.xp - rank.xp)
        xpText:SetText(("%d / %d XP"):format(db.xp, nextRank.xp))
    else
        bar:SetMinMaxValues(0, 1)
        bar:SetValue(1)
        xpText:SetText(("%d XP  (max)"):format(db.xp))
    end

    local spent = db.manaSpent or 0
    local _, tier, nextTier = L.RankFor(spent, C.manaRanks)
    if nextTier then
        manaBar:SetMinMaxValues(0, nextTier.xp - tier.xp)
        manaBar:SetValue(spent - tier.xp)
    else
        manaBar:SetMinMaxValues(0, 1)
        manaBar:SetValue(1)
    end
    manaText:SetText(tier.name)

    countText:SetText(("Buffs %d   Strangers %d   Spam %d"):format(
        db.total, db.strangerCount, (db.spam or 0) + (db.overwrites or 0)))

    local e = db.history[1]
    if e then
        local classic = Classic()
        local xp = e.xp > 0 and ((classic and "|cff1a6e1a+%d|r" or "|cff66ff66+%d|r"):format(e.xp))
            or (classic and "|cff7a6a50no XP|r" or "|cff999999no XP|r")
        lastText:SetText(("Last: %s > %s  %s"):format(e.spell, e.target, xp))
    else
        lastText:SetText("Last: none yet")
    end

    UpdateRows()
    if ns.StatsRefresh then ns.StatsRefresh() end
end

function UI.Init()
    if frame then return end
    local ok, err = pcall(Build)
    if not ok then
        DEFAULT_CHAT_FRAME:AddMessage("|cff66ccff[Buff Master]|r |cffff6060UI error:|r " .. tostring(err))
        frame = nil
        return
    end
    frame:SetShown(Opts().shown)
    UI.Update()
end

-- Returns the new state (true = shown).
function UI.Toggle()
    if not frame then return false end
    local o = Opts()
    o.shown = not o.shown
    frame:SetShown(o.shown)
    return o.shown
end

-- Returns the new state (true = locked).
function UI.ToggleLock()
    local o = Opts()
    o.locked = not o.locked
    return o.locked
end

function UI.ResetPosition()
    local o = Opts()
    o.point, o.x, o.y = "CENTER", 0, -150
    if frame then
        frame:ClearAllPoints()
        frame:SetPoint(o.point, UIParent, o.point, o.x, o.y)
    end
end

---------------------------------------------------------------------------
-- Floating "+XP" popups above the window
---------------------------------------------------------------------------
local FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local pool = {}         -- reusable popup frames
local batch = {}        -- icon -> { xp, n } gathered this frame (group buffs)
local batchQueued = false

local function NewPopup()
    local p = CreateFrame("Frame", nil, frame)
    p:SetSize(120, 32)
    p:SetFrameStrata("HIGH")
    p:Hide()

    p.icon = p:CreateTexture(nil, "ARTWORK")
    p.icon:SetSize(28, 28)
    p.icon:SetPoint("LEFT")
    p.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)  -- trim the default icon border

    p.text = p:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    p.text:SetPoint("LEFT", p.icon, "RIGHT", 5, 0)
    p.text:SetShadowOffset(1, -1)

    local ag = p:CreateAnimationGroup()
    local fadeIn = ag:CreateAnimation("Alpha")
    local rise = ag:CreateAnimation("Translation")
    local fadeOut = ag:CreateAnimation("Alpha")
    local function SetAlpha(a, from, to)
        if a.SetFromAlpha then a:SetFromAlpha(from); a:SetToAlpha(to) else a:SetChange(to - from) end
    end
    SetAlpha(fadeIn, 0, 1);  fadeIn:SetDuration(0.15);  fadeIn:SetOrder(1)
    rise:SetOffset(0, 46);   rise:SetDuration(1.6);     rise:SetOrder(1)
    rise:SetSmoothing("OUT")
    SetAlpha(fadeOut, 1, 0); fadeOut:SetDuration(0.5);  fadeOut:SetOrder(1)
    fadeOut:SetStartDelay(1.1)
    ag:SetScript("OnFinished", function() p:Hide(); p.busy = false end)
    p.anim = ag
    return p
end

local function GetPopup()
    for _, p in ipairs(pool) do
        if not p.busy then return p end
    end
    if #pool >= 6 then return nil end   -- plenty on screen already
    local p = NewPopup()
    pool[#pool + 1] = p
    return p
end

local function Show(icon, xp, n)
    local p = GetPopup()
    if not p then return end
    p.busy = true
    p.icon:SetTexture(icon or FALLBACK_ICON)
    if p.icon.SetDesaturated then p.icon:SetDesaturated(xp <= 0) end

    local count = n > 1 and ("|cffffffff x%d|r"):format(n) or ""
    if xp > 0 then
        p.text:SetText(("+%d%s"):format(xp, count))
        p.text:SetTextColor(1, 0.82, 0)
    else
        p.text:SetText("no XP" .. count)
        p.text:SetTextColor(0.6, 0.6, 0.6)
    end

    -- Slight random sideways offset so back-to-back popups don't overlap exactly.
    p:ClearAllPoints()
    -- Start above the suggestion strip when it's showing.
    local anchor = (UI.suggestFrame and UI.suggestFrame:IsShown()) and UI.suggestFrame or frame
    p:SetPoint("BOTTOM", anchor, "TOP", math.random(-35, 25), 2)
    p:SetAlpha(1)
    p:Show()
    p.anim:Stop()
    p.anim:Play()
end

local function Flush()
    batchQueued = false
    for icon, b in pairs(batch) do Show(icon ~= "none" and icon or nil, b.xp, b.n) end
    wipe(batch)
end

-- Called once per recorded buff. Buffs recorded in the same frame (one group
-- buff hitting five people) are merged into a single popup.
function UI.Popup(icon, xp)
    if not frame or not frame:IsShown() then return end
    local key = icon or "none"
    local b = batch[key] or { xp = 0, n = 0 }
    batch[key] = b
    b.xp, b.n = b.xp + (xp or 0), b.n + 1
    if not batchQueued then
        batchQueued = true
        if C_Timer and C_Timer.After then C_Timer.After(0, Flush) else Flush() end
    end
end

---------------------------------------------------------------------------
-- Suggestion strip above the window:
--   [class] Name               [have ✓] [have ✓] [SUGGESTED]
--           reason
---------------------------------------------------------------------------
local sug
local MAX_HAVE = 4
local CHECK = "Interface\\RaidFrame\\ReadyCheck-Ready"
local CLASS_TEX = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"

local function BuildSuggest()
    sug = CreateFrame("Frame", nil, frame)
    sug:SetHeight(36)
    sug:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, 3)
    sug:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", 0, 3)
    sug:EnableMouse(true)
    sug:Hide()
    UI.suggestFrame = sug

    local bg = sug:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    SetColor(bg, 0, 0, 0, 0.55)
    local parch, border = AddClassicSkin(sug)
    sug.skin = { bg = bg, parch = parch, border = border }

    sug.classIcon = sug:CreateTexture(nil, "ARTWORK")
    sug.classIcon:SetSize(22, 22)
    sug.classIcon:SetPoint("LEFT", 6, 0)

    -- Suggested buff: big icon with a pulsing gold border.
    sug.glow = sug:CreateTexture(nil, "BORDER")
    sug.glow:SetSize(32, 32)
    sug.glow:SetPoint("RIGHT", -4, 0)
    SetColor(sug.glow, 1, 0.82, 0, 1)
    sug.main = sug:CreateTexture(nil, "ARTWORK")
    sug.main:SetSize(28, 28)
    sug.main:SetPoint("CENTER", sug.glow, "CENTER")
    sug.main:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    sug.key = sug:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    sug.key:SetPoint("TOPRIGHT", sug.main, "TOPRIGHT", 1, 1)
    local pulse = sug.glow:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local a = pulse:CreateAnimation("Alpha")
    if a.SetFromAlpha then a:SetFromAlpha(1); a:SetToAlpha(0.25) else a:SetChange(-0.75) end
    a:SetDuration(0.8)
    sug.pulse = pulse

    -- Buffs they already have, greyed with a check mark.
    sug.have = {}
    for i = 1, MAX_HAVE do
        local h = sug:CreateTexture(nil, "ARTWORK")
        h:SetSize(20, 20)
        h:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        local c = sug:CreateTexture(nil, "OVERLAY")
        c:SetSize(12, 12)
        c:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", 3, -3)
        c:SetTexture(CHECK)
        h.check = c
        sug.have[i] = h
    end

    sug.name = sug:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    sug.name:SetPoint("TOPLEFT", sug.classIcon, "TOPRIGHT", 6, 1)
    sug.name:SetJustifyH("LEFT")
    sug.name:SetWordWrap(false)
    sug.reason = sug:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    sug.reason:SetPoint("BOTTOMLEFT", sug.classIcon, "BOTTOMRIGHT", 6, -1)
    sug.reason:SetJustifyH("LEFT")
    sug.reason:SetWordWrap(false)

    sug:SetScript("OnEnter", function(self)
        local d = self.data
        if not d then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        if d.spell then
            GameTooltip:AddLine("Suggested: " .. d.spell, 1, 0.82, 0)
        else
            GameTooltip:AddLine("Nothing to add", 1, 0.82, 0)
        end
        GameTooltip:AddLine(d.reason, 1, 1, 1, true)
        for _, h in ipairs(d.have or {}) do
            GameTooltip:AddLine(("|T%s:0|t %s - %s"):format(CHECK, h.label or "?",
                h.by == "you" and "yours, still running" or "already on them"), 0.6, 1, 0.6)
        end
        if d.blind then
            GameTooltip:AddLine("Can't see their buffs right now (combat), suggesting by class only.",
                1, 0.6, 0.2, true)
        end
        if d.key and d.spell then
            GameTooltip:AddLine(d.paused and ("[" .. d.key .. "] is paused until combat ends.")
                or ("Press [" .. d.key .. "] to cast it."), 0.6, 0.8, 1)
        elseif d.spell then
            GameTooltip:AddLine("Tip: /buffmaster bind <key> to cast this with one key.", 0.6, 0.6, 0.6)
        end
        GameTooltip:Show()
    end)
    sug:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- d = nil to hide, or { icon, spell, have = { {icon,label,by} }, target, class, role, reason, blind }
function UI.SetSuggestion(d)
    if not frame then return end
    if not d then
        if sug then sug:Hide(); sug.pulse:Stop(); sug.data = nil end
        return
    end
    if not sug then BuildSuggest() end
    sug.data = d

    -- Class icon and coloured name.
    local tc = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[d.class]
    if tc then
        sug.classIcon:SetTexture(CLASS_TEX)
        sug.classIcon:SetTexCoord(tc[1], tc[2], tc[3], tc[4])
    else
        sug.classIcon:SetTexture(nil)
    end
    local classic = Classic()
    sug.skin.bg:SetShown(not classic)
    sug.skin.parch:SetShown(classic)
    sug.skin.border:SetShown(classic)
    local col = RAID_CLASS_COLORS and RAID_CLASS_COLORS[d.class]
    if classic then
        Ink(sug.name, false)   -- class colours are hard to read on parchment; the icon shows the class
    elseif col then
        Ink(sug.name, false, col.r, col.g, col.b)
    else
        Ink(sug.name, false, 1, 0.82, 0)
    end
    Ink(sug.reason, true, 0.5, 0.5, 0.5)
    sug.name:SetText((d.target or "?") .. (d.role and (" (" .. d.role:lower() .. ")") or ""))
    local reason = d.blind and "by class (can't see buffs)" or d.reason
    if d.key and d.paused and d.icon then reason = "keybind paused in combat" end
    sug.reason:SetText(reason)
    if d.key and d.icon then
        sug.key:SetText(d.key)
        if d.paused then sug.key:SetTextColor(0.5, 0.5, 0.5) else sug.key:SetTextColor(1, 1, 1) end
        sug.key:Show()
    else
        sug.key:Hide()
    end
    if sug.main.SetDesaturated then sug.main:SetDesaturated(d.paused and d.key and true or false) end

    -- Right side, laid out right to left: suggested icon, then the ones they have.
    local right = sug
    local rightPoint, rightX = "RIGHT", -4
    if d.icon then
        sug.main:SetTexture(d.icon)
        sug.glow:Show(); sug.main:Show()
        if not sug.pulse:IsPlaying() then sug.pulse:Play() end
        right, rightPoint, rightX = sug.glow, "LEFT", -5
    else
        sug.glow:Hide(); sug.main:Hide(); sug.pulse:Stop()
    end
    local leftmost = right
    local n = d.have and #d.have or 0
    for i = 1, MAX_HAVE do
        local h = sug.have[i]
        local info = d.have and d.have[n - i + 1]   -- highest priority ends up leftmost
        if info and i <= n then
            h:ClearAllPoints()
            h:SetPoint("RIGHT", right, rightPoint, rightX, 0)
            h:SetTexture(info.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            if h.SetDesaturated then h:SetDesaturated(true) end
            h:SetAlpha(0.8)
            h:Show(); h.check:Show()
            right, rightPoint, rightX = h, "LEFT", -4
            leftmost = h
        else
            h:Hide(); h.check:Hide()
        end
    end

    -- Text stops short of the icons.
    local anchorTo = (leftmost == sug) and sug or leftmost
    local anchorPoint = (leftmost == sug) and "RIGHT" or "LEFT"
    sug.name:SetPoint("RIGHT", anchorTo, anchorPoint, -4, 0)
    sug.reason:SetPoint("RIGHT", anchorTo, anchorPoint, -4, 0)
    sug:Show()
end

-- Switch style live. Returns the new style, or nil if the name is unknown.
function UI.SetStyle(style)
    if style ~= "classic" and style ~= "modern" then return nil end
    Opts().style = style
    UI.Update()
    if ns.UpdateSuggestion then ns.UpdateSuggestion() end
    return style
end
