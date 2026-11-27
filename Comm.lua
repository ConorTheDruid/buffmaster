-- Buff Master: talking to other Buff Master users, thank-you toasts, thanks stats.
--
-- Messages (hidden add-on messages, prefix "BuffMaster"):
--   B1|spellId|effect|class          you buffed the receiver (whisper)
--   G1|spellId|effect|class|onlyFor  group buff (party/raid); onlyFor = class token or "ALL"
--   T1|effect|class                  receiver thanks the buffer (whisper)
-- `class` is always the SENDER's class token.
local ADDON, ns = ...
local C = ns.Config

local Comm = {}
ns.Comm = Comm

local PREFIX = "BuffMaster"
local SEND_GAP = 0.25          -- seconds between queued messages
local TOAST_LIFE = 25          -- seconds a thank-you toast stays up
local MAX_TOASTS = 3

local myClass
local queue = {}               -- { msg, channel, target }
local sending = false
local sentTo = {}              -- key -> { t, class, effect, thanked } buffs you gave (this session)
local lastToast = {}           -- key|effect -> time, so rebuffs don't spam toasts
local lastGroupMsg = {}        -- spellId -> time, one group message per cast
local lastBuffer               -- { sender, effect, t } most recent player who buffed you
local seenAuras = {}           -- "name|sourceGUID" -> expirationTime, your own buffs
local aurasSeeded = false

local function Print(msg) if ns.Print then ns.Print(msg) end end
local function Debug(msg) if ns.IsDebug and ns.IsDebug() then Print("debug: " .. msg) end end
local function Settings() return BuffMasterDB.settings end

-- Normalised player key: lower-case, realm stripped for your own realm, first word only
-- (this client sometimes adds a surname: "Facelock Cleanfuse" vs "Facelock").
local function Key(name)
    if not name or name == "" then return nil end
    local short = Ambiguate and Ambiguate(name, "none") or name
    local first, rest = short:match("^(%S+)(.*)$")
    local realm = (rest or ""):match("%-(.+)$")
    return (first .. (realm and ("-" .. realm) or "")):lower()
end

local function DisplayName(name)
    return Ambiguate and Ambiguate(name, "short") or name
end

local function DB()
    local db = BuffMasterCharDB
    db.thanksReceived = db.thanksReceived or 0
    db.thanksGiven    = db.thanksGiven or 0
    db.thanksByClass  = db.thanksByClass or {}   -- class -> { opps, thanks }
    db.thanksBonusDay = db.thanksBonusDay or {}  -- player key -> "YYYY-MM-DD" of last bonus
    db.receivedByClass = db.receivedByClass or {} -- class -> buffs received from Buff Master users
    db.peers          = db.peers or {}           -- player key -> true
    db.gotTotal       = db.gotTotal or 0         -- buffs other players cast on you
    db.gotByEffect    = db.gotByEffect or {}     -- effect -> count
    db.gotByClass     = db.gotByClass or {}      -- caster class -> count
    db.gotFrom        = db.gotFrom or {}         -- player key -> { name, class, total, byEffect }
    db.peerCount      = db.peerCount or 0
    return db
end

local function ClassStats(class)
    local t = DB().thanksByClass
    local c = t[class] or { opps = 0, thanks = 0 }
    t[class] = c
    return c
end

local function NotePeer(sender)
    local db, key = DB(), Key(sender)
    if key and not db.peers[key] then
        db.peers[key] = true
        db.peerCount = db.peerCount + 1
    end
end

---------------------------------------------------------------------------
-- Sending (queued, throttled, held during instance combat)
---------------------------------------------------------------------------
local function RawSend(msg, channel, target)
    local send = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage
    if not send then return false end
    local ok, err = pcall(send, PREFIX, msg, channel, target)
    if not ok then Debug("send failed: " .. tostring(err)) end
    return ok
end

local function Blocked()
    -- Add-on messages can be restricted during instance combat on this engine.
    local inInstance = IsInInstance and IsInInstance()
    return InCombatLockdown and InCombatLockdown() and inInstance
end

local function Pump()
    if Blocked() then sending = false return end   -- resumes on PLAYER_REGEN_ENABLED
    local m = table.remove(queue, 1)
    if not m then sending = false return end
    RawSend(m.msg, m.channel, m.target)
    Debug(("sent %s to %s %s"):format(m.msg, m.channel, tostring(m.target or "")))
    if C_Timer and C_Timer.After then C_Timer.After(SEND_GAP, Pump) else Pump() end
end

local function Send(msg, channel, target)
    if #queue >= 30 then return end   -- don't let a backlog grow forever
    queue[#queue + 1] = { msg = msg, channel = channel, target = target }
    if not sending then sending = true; Pump() end
end

local function GroupChannel()
    if IsInRaid and IsInRaid() then return "RAID" end
    if IsInGroup and IsInGroup() then return "PARTY" end
    return nil
end

---------------------------------------------------------------------------
-- You buffed someone (called from Core after a recorded buff)
---------------------------------------------------------------------------
function Comm.OnBuffGiven(info)
    local key = Key(info.name)
    if not key then return end
    local now = GetTime()

    -- A thank-you "opportunity": first buff on this player within the thanks window.
    local rec = sentTo[key]
    if not rec or now - rec.t > C.thanksWindow then
        sentTo[key] = { t = now, class = info.class, effect = info.effect, thanked = false }
        if info.class then
            local c = ClassStats(info.class)
            c.opps = c.opps + 1
        end
    else
        rec.t, rec.effect = now, info.effect
    end

    if not Settings().shareBuffs then return end
    if info.group then
        local ch = GroupChannel()
        if ch and (not lastGroupMsg[info.spellId] or now - lastGroupMsg[info.spellId] > 2) then
            lastGroupMsg[info.spellId] = now
            Send(("G1|%d|%s|%s|%s"):format(info.spellId, info.effect, myClass or "?",
                info.groupClass or "ALL"), ch)
        end
    else
        Send(("B1|%d|%s|%s"):format(info.spellId, info.effect, myClass or "?"), "WHISPER", info.name)
    end
end

---------------------------------------------------------------------------
-- "Thank you!" celebration toast: slides in upper-middle, glows, fades.
-- Follows the window style (classic parchment or modern dark). Queued, so
-- several thanks in a row play one after another.
---------------------------------------------------------------------------
local cel
local celQueue = {}
local CEL_HOLD = 5.5

local function Nth(n)
    local tens, ones = n % 100, n % 10
    if tens >= 11 and tens <= 13 then return n .. "th" end
    return n .. (({ "st", "nd", "rd" })[ones] or "th")
end

local function CelColor(tex, r, g, b, a)
    if tex.SetColorTexture then tex:SetColorTexture(r, g, b, a) else tex:SetTexture(r, g, b, a) end
end

local function IsClassicStyle()
    local ui = BuffMasterDB.settings.ui
    return ui and ui.style == "classic"
end

local function PlayCelebrationSound()
    if not (PlaySound and SOUNDKIT) then return end
    for _, k in ipairs({ "UI_EPICLOOT_TOAST", "IG_QUEST_LIST_COMPLETE", "READY_CHECK" }) do
        if SOUNDKIT[k] then pcall(PlaySound, SOUNDKIT[k]) return end
    end
end

-- Shared look and behaviour for both toasts ("X buffed you" and "Thank you!"):
-- classic parchment or modern dark panel, glowing icon, pop-in animation, and
-- they stay up while your mouse is over them.
local function MakePanel(f)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    CelColor(f.bg, 0, 0, 0, 0.8)
    f.lineTop = f:CreateTexture(nil, "BORDER")
    f.lineTop:SetPoint("TOPLEFT"); f.lineTop:SetPoint("TOPRIGHT"); f.lineTop:SetHeight(2)
    CelColor(f.lineTop, 1, 0.82, 0, 0.9)
    f.lineBot = f:CreateTexture(nil, "BORDER")
    f.lineBot:SetPoint("BOTTOMLEFT"); f.lineBot:SetPoint("BOTTOMRIGHT"); f.lineBot:SetHeight(2)
    CelColor(f.lineBot, 1, 0.82, 0, 0.9)
    f.parch = f:CreateTexture(nil, "BACKGROUND", nil, -1)
    f.parch:SetPoint("TOPLEFT", 5, -5)
    f.parch:SetPoint("BOTTOMRIGHT", -5, 5)
    if f.parch:SetTexture("Interface\\Spellbook\\Spellbook-Page-1") == false then
        CelColor(f.parch, 0.86, 0.76, 0.56, 1)
    else
        f.parch:SetTexCoord(0.08, 0.62, 0.12, 0.42)
    end
    f.border = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f.border:SetAllPoints()
    f.border:SetFrameLevel(f:GetFrameLevel())
    if f.border.SetBackdrop then
        f.border:SetBackdrop({ edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 20,
            insets = { left = 5, right = 5, top = 5, bottom = 5 } })
    end
end

-- texts = { { fontstring, "title" | "body" | "sub" }, ... }
local function StylePanel(f, texts)
    local classic = IsClassicStyle()
    f.bg:SetShown(not classic)
    f.lineTop:SetShown(not classic)
    f.lineBot:SetShown(not classic)
    f.parch:SetShown(classic)
    f.border:SetShown(classic)
    for _, t in ipairs(texts) do
        local fs, role = t[1], t[2]
        if classic then
            if role == "title" then fs:SetTextColor(0.45, 0.25, 0.02)
            elseif role == "body" then fs:SetTextColor(0.24, 0.14, 0.04)
            else fs:SetTextColor(0.45, 0.32, 0.14) end
            fs:SetShadowOffset(0, 0)
        else
            if role == "title" then fs:SetTextColor(1, 0.82, 0)
            elseif role == "body" then fs:SetTextColor(1, 1, 1)
            else fs:SetTextColor(0.8, 0.8, 0.8) end
            fs:SetShadowOffset(1, -1)
        end
    end
end

local function MakeGlowIcon(f, size)
    f.glow = f:CreateTexture(nil, "ARTWORK", nil, -1)
    f.glow:SetSize(size + 6, size + 6)
    f.glow:SetPoint("LEFT", 12, 0)
    CelColor(f.glow, 1, 0.82, 0, 0.9)
    local pulse = f.glow:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local pa = pulse:CreateAnimation("Alpha")
    if pa.SetFromAlpha then pa:SetFromAlpha(1); pa:SetToAlpha(0.2) else pa:SetChange(-0.8) end
    pa:SetDuration(0.6)
    f.pulse = pulse
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(size, size)
    f.icon:SetPoint("CENTER", f.glow, "CENTER")
    f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
end

-- Pop in (fade + slight grow), hold until `expires` while the mouse isn't over it,
-- then fade out and call onGone(f).
local function MakeLifecycle(f, onGone)
    local inAnim = f:CreateAnimationGroup()
    local a = inAnim:CreateAnimation("Alpha")
    if a.SetFromAlpha then a:SetFromAlpha(0); a:SetToAlpha(1) else a:SetChange(1) end
    a:SetDuration(0.3)
    local sc = inAnim:CreateAnimation("Scale")
    if sc.SetScaleFrom then sc:SetScaleFrom(0.85, 0.85); sc:SetScaleTo(1, 1); sc:SetDuration(0.3) end
    f.inAnim = inAnim

    local outAnim = f:CreateAnimationGroup()
    local o = outAnim:CreateAnimation("Alpha")
    if o.SetFromAlpha then o:SetFromAlpha(1); o:SetToAlpha(0) else o:SetChange(-1) end
    o:SetDuration(0.7)
    outAnim:SetScript("OnFinished", function()
        f:Hide()
        f:SetAlpha(1)
        if f.pulse then f.pulse:Stop() end
        onGone(f)
    end)
    f.outAnim = outAnim

    f:SetScript("OnUpdate", function(self)
        if self.expires and not self.outAnim:IsPlaying() and GetTime() > self.expires
            and not self:IsMouseOver() then
            self.expires = nil
            self.outAnim:Play()
        end
    end)
    -- Right-click dismisses straight away.
    f:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then
            self.expires = nil
            self.inAnim:Stop(); self.outAnim:Stop()
            self:Hide()
            if self.pulse then self.pulse:Stop() end
            onGone(self)
        end
    end)
end

local function PopIn(f, hold)
    f.expires = GetTime() + hold
    f.outAnim:Stop()
    f:SetAlpha(1)
    f:Show()
    f.inAnim:Stop()
    f.inAnim:Play()
    if f.pulse then f.pulse:Play() end
end

local function EmoteLabel(token)
    return token:sub(1, 1) .. token:sub(2):lower()
end

local ShowNextCelebration

local function BuildCelebration()
    cel = CreateFrame("Frame", "BuffMasterThanksToast", UIParent)
    cel:SetSize(320, 112)
    cel:SetPoint("CENTER", UIParent, "CENTER", 0, 190)
    cel:SetFrameStrata("DIALOG")
    cel:EnableMouse(true)
    cel:Hide()
    MakePanel(cel)
    MakeGlowIcon(cel, 44)
    cel.glow:ClearAllPoints()
    cel.glow:SetPoint("TOPLEFT", 12, -12)

    cel.title = cel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    cel.title:SetPoint("TOPLEFT", cel.glow, "TOPRIGHT", 12, 0)
    cel.title:SetText("Thank you!")
    cel.line1 = cel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    cel.line1:SetPoint("TOPLEFT", cel.title, "BOTTOMLEFT", 0, -3)
    cel.line1:SetPoint("RIGHT", cel, "RIGHT", -12, 0)
    cel.line1:SetJustifyH("LEFT")
    cel.line2 = cel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cel.line2:SetPoint("TOPLEFT", cel.line1, "BOTTOMLEFT", 0, -3)
    cel.line2:SetPoint("RIGHT", cel, "RIGHT", -12, 0)
    cel.line2:SetJustifyH("LEFT")

    -- Reply buttons: emote back at them.
    cel.replyLabel = cel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cel.replyLabel:SetPoint("BOTTOMLEFT", 14, 16)
    cel.replyLabel:SetText("Reply:")
    cel.replies = {}
    local prev
    for i = 1, 3 do
        local b = CreateFrame("Button", nil, cel, "UIPanelButtonTemplate")
        b:SetSize(70, 22)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0)
        else b:SetPoint("LEFT", cel.replyLabel, "RIGHT", 8, 0) end
        cel.replies[i] = b
        prev = b
    end

    MakeLifecycle(cel, function() ShowNextCelebration() end)
end

ShowNextCelebration = function()
    local d = table.remove(celQueue, 1)
    if not d then return end
    if not cel then BuildCelebration() end
    StylePanel(cel, { { cel.title, "title" }, { cel.line1, "body" }, { cel.line2, "sub" },
        { cel.replyLabel, "sub" } })
    local classic = IsClassicStyle()

    cel.icon:SetTexture(d.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    local col = RAID_CLASS_COLORS and RAID_CLASS_COLORS[d.class]
    local name = d.name
    if col and not classic then
        name = ("|cff%02x%02x%02x%s|r"):format(col.r * 255, col.g * 255, col.b * 255, name)
    end
    cel.line1:SetText(("%s thanked you for %s"):format(name, d.spell or "your buff"))
    local xp = d.bonus > 0
        and ((classic and "|cff1a6e1a+%d XP|r" or "|cff66ff66+%d XP|r"):format(d.bonus))
        or "bonus already earned today"
    cel.line2:SetText(("%s  -  your %s thank-you"):format(xp, Nth(d.count)))

    local emotes = C.thankReplyEmotes or { "HUG", "SMILE", "WAVE" }
    for i, b in ipairs(cel.replies) do
        local token = emotes[i]
        if token then
            b:SetText(EmoteLabel(token))
            b:Enable()
            b:Show()
            b:SetScript("OnClick", function(self)
                if d.preview then
                    Print("Preview: would /" .. token:lower() .. " " .. d.name)
                else
                    local unit = ns.FindUnit and ns.FindUnit(d.sender)
                    pcall(DoEmote, token, unit or d.name)
                end
                for _, other in ipairs(cel.replies) do other:Disable() end
                self:SetText("Sent!")
                cel.expires = GetTime() + 1.5
            end)
        else
            b:Hide()
        end
    end

    PopIn(cel, CEL_HOLD)
    PlayCelebrationSound()
end

local function Celebrate(d)
    celQueue[#celQueue + 1] = d
    if not (cel and cel:IsShown()) then ShowNextCelebration() end
end

---------------------------------------------------------------------------
-- Someone thanked you
---------------------------------------------------------------------------
local function Thanked(sender, how)
    local key = Key(sender)
    local rec = key and sentTo[key]
    if not rec or GetTime() - rec.t > C.thanksWindow then
        Debug("thanks from " .. tostring(sender) .. " ignored (no recent buff from you)")
        return
    end
    if rec.thanked then return end   -- Thank button sends both an emote and a message
    rec.thanked = true

    local db = DB()
    db.thanksReceived = db.thanksReceived + 1
    if rec.class then
        local c = ClassStats(rec.class)
        c.thanks = c.thanks + 1
    end

    local today = date("%Y-%m-%d")
    local bonus = 0
    if db.thanksBonusDay[key] ~= today then
        db.thanksBonusDay[key] = today
        bonus = C.thanksBonus or 0
    end

    local note = bonus > 0 and ("|cff66ff66+%d XP|r"):format(bonus) or "|cff999999bonus already earned today|r"
    if Settings().chatLog then
        Print(("|cffff80c0%s (%s) thanked you!|r %s"):format(DisplayName(sender),
            ns.ClassLabel(rec.class), note))
    end
    if bonus > 0 then ns.AddBonusXP(bonus) end
    if ns.UI then ns.UI.Update() end
    local info = ns.EffectInfo and ns.EffectInfo[rec.effect]
    Celebrate({
        name = DisplayName(sender), sender = sender, class = rec.class,
        icon = info and info.icon, spell = info and info.label,
        bonus = bonus, count = db.thanksReceived,
    })
    Debug("thanks via " .. how)
end

---------------------------------------------------------------------------
-- Thanking someone who buffed you: /thank + a random friendly emote, and a
-- hidden thanks message (ignored if they don't run Buff Master).
---------------------------------------------------------------------------
local function DoThank(sender, effect)
    local unit = ns.FindUnit and ns.FindUnit(sender)
    local who = unit or DisplayName(sender)
    pcall(DoEmote, "THANK", who)
    local list = C.thankEmotes or {}
    if #list > 0 then pcall(DoEmote, list[math.random(#list)], who) end
    Send(("T1|%s|%s"):format(effect or "?", myClass or "?"), "WHISPER", sender)
    DB().thanksGiven = DB().thanksGiven + 1
    if lastBuffer and Key(lastBuffer.sender) == Key(sender) then lastBuffer.thanked = true end
end

function Comm.ThankBack()
    if not lastBuffer or GetTime() - lastBuffer.t > 300 then
        Print("Nobody has buffed you in the last 5 minutes.")
        return
    end
    if lastBuffer.thanked then
        Print("You already thanked " .. DisplayName(lastBuffer.sender) .. ".")
        return
    end
    DoThank(lastBuffer.sender, lastBuffer.effect)
end

---------------------------------------------------------------------------
-- Toasts: "X buffed you with Y  [Thank]"
---------------------------------------------------------------------------
local toasts = {}

local function SetColor(tex, r, g, b, a)
    if tex.SetColorTexture then tex:SetColorTexture(r, g, b, a) else tex:SetTexture(r, g, b, a) end
end

local function LayoutToasts()
    local y = -140
    for _, t in ipairs(toasts) do
        if t:IsShown() then
            t:ClearAllPoints()
            t:SetPoint("TOP", UIParent, "TOP", 0, y)
            y = y - (t:GetHeight() + 6)
        end
    end
end

local function HideToast(t)
    t:Hide()
    t.busy = false
    LayoutToasts()
end

local function NewToast()
    local t = CreateFrame("Frame", nil, UIParent)
    t:SetSize(320, 64)
    t:SetFrameStrata("DIALOG")
    t:EnableMouse(true)
    t:Hide()
    MakePanel(t)
    MakeGlowIcon(t, 36)

    t.button = CreateFrame("Button", nil, t, "UIPanelButtonTemplate")
    t.button:SetSize(76, 24)
    t.button:SetText("Thank")

    t.who = t:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    t.who:SetJustifyH("LEFT")
    t.who:SetWordWrap(false)
    t.spell = t:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t.spell:SetJustifyH("LEFT")
    t.spell:SetWordWrap(false)

    -- Milestone row (hidden unless this buff hit one).
    t.sub = t:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t.sub:SetJustifyH("LEFT")
    t.say = CreateFrame("Button", nil, t, "UIPanelButtonTemplate")
    t.say:SetSize(56, 22)
    t.say:SetText("Say")
    t.whisper = CreateFrame("Button", nil, t, "UIPanelButtonTemplate")
    t.whisper:SetSize(70, 22)
    t.whisper:SetText("Whisper")

    MakeLifecycle(t, function(self) self.busy = false; LayoutToasts() end)
    return t
end

local function Ordinal(n)
    local tens, ones = n % 100, n % 10
    if tens >= 11 and tens <= 13 then return n .. "th" end
    return n .. (({ "st", "nd", "rd" })[ones] or "th")
end

local function IsMilestone(n)
    for _, m in ipairs(C.receivedMilestones or {}) do if m == n then return true end end
    return false
end

local function SendChat(msg, channel, target)
    local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    if send then pcall(send, msg, channel, nil, target) end
end

-- Count a buff someone cast on you. Returns a milestone table or nil.
local lastCounted = {}   -- key|effect -> time, so spam rebuffs don't inflate counts
local function CountReceived(sender, effect, senderClass, spellName)
    local key = Key(sender)
    if not key then return nil end
    local ck = key .. "|" .. effect
    if lastCounted[ck] and GetTime() - lastCounted[ck] < 60 then return nil end
    lastCounted[ck] = GetTime()

    local db = DB()
    db.gotTotal = db.gotTotal + 1
    db.gotByEffect[effect] = (db.gotByEffect[effect] or 0) + 1
    if senderClass and senderClass ~= "?" then
        db.gotByClass[senderClass] = (db.gotByClass[senderClass] or 0) + 1
    end
    local p = db.gotFrom[key] or { total = 0, byEffect = {} }
    db.gotFrom[key] = p
    p.name, p.class = DisplayName(sender), senderClass ~= "?" and senderClass or p.class
    p.total = p.total + 1
    p.byEffect[effect] = (p.byEffect[effect] or 0) + 1

    local name, n = DisplayName(sender), p.byEffect[effect]
    if IsMilestone(n) then
        return {
            line = ("%s %s from them!"):format(Ordinal(n), spellName),
            whisper = C.milestoneWhisper:format(name, Ordinal(n), spellName),
            say = C.milestoneSay:format(name, spellName, Ordinal(n)),
        }
    elseif IsMilestone(p.total) then
        return {
            line = ("%s buff from them overall!"):format(Ordinal(p.total)),
            whisper = C.milestoneWhisperTotal:format(name, p.total),
            say = C.milestoneSayTotal:format(name, p.total),
        }
    end
    return nil
end

local function ShowToast(sender, spellId, effect, senderClass, preview)
    local key = Key(sender)
    local spellName = (ns.SpellName and ns.SpellName(spellId)) or effect
    local milestone
    if preview then
        -- Preview: nothing is counted or remembered, and nothing can be sent.
        milestone = preview ~= true and preview or nil
    else
        if not (lastBuffer and Key(lastBuffer.sender) == key and GetTime() - lastBuffer.t < 5) then
            lastBuffer = { sender = sender, effect = effect, t = GetTime() }
        end
        milestone = CountReceived(sender, effect, senderClass, spellName)
    end
    if milestone and not preview then
        Print(("|cffffd100%s|r (%s)"):format(milestone.line, DisplayName(sender)))
    end

    if not preview and not Settings().thankToasts then return end
    local tk = (key or "?") .. "|" .. effect
    if not preview and not milestone and lastToast[tk] and GetTime() - lastToast[tk] < 120 then return end
    lastToast[tk] = GetTime()

    local t
    for _, x in ipairs(toasts) do if not x.busy then t = x break end end
    if not t then
        if #toasts >= MAX_TOASTS then t = toasts[1] else t = NewToast(); toasts[#toasts + 1] = t end
    end
    t.busy = true
    StylePanel(t, { { t.who, "body" }, { t.spell, "title" }, { t.sub, "title" } })
    local classic = IsClassicStyle()

    local col = RAID_CLASS_COLORS and RAID_CLASS_COLORS[senderClass]
    local hex = (col and not classic) and ("|cff%02x%02x%02x"):format(col.r * 255, col.g * 255, col.b * 255) or ""
    t.icon:SetTexture((ns.SpellIcon and ns.SpellIcon(spellId)) or "Interface\\Icons\\INV_Misc_QuestionMark")
    t.who:SetText(("%s%s%s buffed you with"):format(hex, DisplayName(sender), hex ~= "" and "|r" or ""))
    t.spell:SetText(spellName)

    t.button:Enable()
    t.button:SetText("Thank")
    t.button:SetScript("OnClick", function(btn)
        if preview then
            Print("Preview: would /thank " .. DisplayName(sender))
        else
            DoThank(sender, effect)
        end
        btn:SetText("Thanked!")
        btn:Disable()
        if not milestone then t.expires = GetTime() + 1.5 end
    end)

    -- Layout: icon left, Thank button right, two text lines between.
    t.glow:ClearAllPoints()
    t.button:ClearAllPoints()
    t.who:ClearAllPoints(); t.spell:ClearAllPoints(); t.sub:ClearAllPoints()
    if milestone then
        t:SetHeight(96)
        t.glow:SetPoint("TOPLEFT", 12, -12)
        t.button:SetPoint("TOPRIGHT", -12, -16)
        t.sub:SetPoint("BOTTOMLEFT", 14, 16)
        t.say:ClearAllPoints(); t.say:SetPoint("BOTTOMRIGHT", -12, 12)
        t.whisper:ClearAllPoints(); t.whisper:SetPoint("RIGHT", t.say, "LEFT", -4, 0)
        t.sub:SetPoint("RIGHT", t.whisper, "LEFT", -6, 0)
        t.sub:SetText(milestone.line)
        for _, b in ipairs({ { t.whisper, "WHISPER", milestone.whisper }, { t.say, "SAY", milestone.say } }) do
            local btn, channel, msg = b[1], b[2], b[3]
            btn:Enable()
            btn:SetScript("OnClick", function(self)
                if preview then
                    Print("Preview: would " .. channel:lower() .. ": " .. msg)
                else
                    SendChat(msg, channel, channel == "WHISPER" and sender or nil)
                end
                self:Disable()
            end)
            btn:Show()
        end
        t.sub:Show()
    else
        t:SetHeight(64)
        t.glow:SetPoint("LEFT", 12, 0)
        t.button:SetPoint("RIGHT", -12, 0)
        t.sub:Hide(); t.whisper:Hide(); t.say:Hide()
    end
    t.who:SetPoint("TOPLEFT", t.glow, "TOPRIGHT", 10, -2)
    t.who:SetPoint("RIGHT", t.button, "LEFT", -8, 0)
    t.spell:SetPoint("TOPLEFT", t.who, "BOTTOMLEFT", 0, -4)
    t.spell:SetPoint("RIGHT", t.button, "LEFT", -8, 0)

    PopIn(t, milestone and 60 or TOAST_LIFE)
    LayoutToasts()
    if PlaySound and SOUNDKIT and SOUNDKIT.IG_CHAT_EMOTE_BUTTON then
        PlaySound(SOUNDKIT.IG_CHAT_EMOTE_BUTTON)
    end
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function IsMe(sender)
    return Key(sender) == Key(UnitName("player"))
end

local function OnAddonMessage(prefix, msg, channel, sender)
    if prefix ~= PREFIX or not sender or IsMe(sender) then return end
    local kind, a, b, c, d = strsplit("|", msg)
    NotePeer(sender)

    if kind == "B1" or kind == "G1" then
        local spellId, effect, senderClass = tonumber(a), b, c
        if not spellId or not effect then return end
        if kind == "G1" and d ~= "ALL" and d ~= myClass then return end  -- class blessing, not you
        local db = DB()
        if senderClass and senderClass ~= "?" then
            db.receivedByClass[senderClass] = (db.receivedByClass[senderClass] or 0) + 1
        end
        ShowToast(sender, spellId, effect, senderClass)
    elseif kind == "T1" then
        Thanked(sender, "Buff Master")
    end
end

-- Plain /thank from anyone (with or without the add-on). English text only.
local function OnTextEmote(text, sender)
    if not text or not sender or IsMe(sender) then return end
    local ok, hit = pcall(function()
        local lower = text:lower()
        return lower:find("thank") and lower:find(" you") and true or false
    end)
    if ok and hit then Thanked(sender, "/thank") end
end

---------------------------------------------------------------------------
-- Watching your own buffs, so players WITHOUT Buff Master get a toast too.
-- The caster is only known if they're a unit to you (target, group, mouseover,
-- nameplate); unknown casters are skipped.
---------------------------------------------------------------------------
local function IsSecret(v) return issecretvalue and issecretvalue(v) or false end

local function ReadOwnAura(i)
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        local a = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
        if not a then return nil end
        return a.name, a.spellId, a.sourceUnit, a.expirationTime
    elseif UnitAura then
        local name, _, _, _, _, exp, src, _, _, id = UnitAura("player", i, "HELPFUL")
        return name, id, src, exp
    end
end

local function ScanOwnBuffs()
    local found = {}
    local ok, err = pcall(function()
        for i = 1, 40 do
            local name, id, src, exp = ReadOwnAura(i)
            if IsSecret(name) or IsSecret(src) then error("secret aura data") end
            if not name then break end
            local def = ns.LookupBuff and ns.LookupBuff(name, id)
            if def and src and UnitIsPlayer(src) and not UnitIsUnit(src, "player") then
                local guid = UnitGUID(src)
                local k = name .. "|" .. tostring(guid)
                found[k] = exp or 0
                local before = seenAuras[k]
                -- New buff, or the same buff refreshed (later expiry).
                if aurasSeeded and (not before or (exp and before and exp > before + 1)) then
                    local sender = GetUnitName and GetUnitName(src, true) or UnitName(src)
                    local _, class = UnitClass(src)
                    ShowToast(sender, id or def.ids[1], def.effect or def.family, class)
                end
            end
        end
    end)
    if not ok then Debug("own buff scan: " .. tostring(err)) return end
    seenAuras = found
    aurasSeeded = true
end

---------------------------------------------------------------------------
-- Slash commands (called from Core)
---------------------------------------------------------------------------
local function ShowThanks()
    local db = DB()
    Print(("Thanks received %d, given %d, Buff Masters met %d"):format(
        db.thanksReceived, db.thanksGiven, db.peerCount))
    local list = {}
    for class, s in pairs(db.thanksByClass) do
        if s.opps > 0 then list[#list + 1] = { class = class, opps = s.opps, thanks = s.thanks } end
    end
    if #list == 0 then Print("No thank-you data yet. Buff some people!") return end
    table.sort(list, function(x, y) return x.thanks / x.opps > y.thanks / y.opps end)
    Print("Thank rate by class (most grateful first):")
    for _, e in ipairs(list) do
        Print(("  %s: %d%%  (%d of %d)"):format(ns.ClassLabel(e.class),
            math.floor(100 * e.thanks / e.opps + 0.5), e.thanks, e.opps))
    end
    local rec = {}
    for class, n in pairs(db.receivedByClass) do rec[#rec + 1] = { class = class, n = n } end
    if #rec > 0 then
        table.sort(rec, function(x, y) return x.n > y.n end)
        local parts = {}
        for _, e in ipairs(rec) do parts[#parts + 1] = ("%s %d"):format(ns.ClassLabel(e.class), e.n) end
        Print("Buffed you (Buff Master users): " .. table.concat(parts, ", "))
    end
end

function Comm.Slash(cmd, arg)
    local s = Settings()
    if cmd == "thanks" then
        ShowThanks()
    elseif cmd == "testthanks" then
        local info = ns.EffectInfo and (ns.EffectInfo.kings or ns.EffectInfo.fortitude or ns.EffectInfo.wild)
        Celebrate({ name = "Facelock", class = "WARRIOR", icon = info and info.icon,
            spell = info and info.label or "Kings", bonus = C.thanksBonus or 5,
            count = DB().thanksReceived + 1 })
    elseif cmd == "thankback" then
        Comm.ThankBack()
    elseif cmd == "received" then
        local db = DB()
        Print(("Buffs received from other players: %d"):format(db.gotTotal))
        local list = {}
        for _, p in pairs(db.gotFrom) do list[#list + 1] = p end
        table.sort(list, function(x, y) return x.total > y.total end)
        for i = 1, math.min(10, #list) do
            local p = list[i]
            local parts = {}
            for effect, n in pairs(p.byEffect) do
                local info = ns.EffectInfo and ns.EffectInfo[effect]
                parts[#parts + 1] = ("%s %d"):format(info and info.label or effect, n)
            end
            Print(("  %s (%s): %d  - %s"):format(p.name or "?", ns.ClassLabel(p.class),
                p.total, table.concat(parts, ", ")))
        end
    elseif cmd == "share" then
        s.shareBuffs = (arg ~= "off")
        Print("Sharing buffs with other Buff Master users " .. (s.shareBuffs and "on" or "off"))
    elseif cmd == "toasts" then
        s.thankToasts = (arg ~= "off")
        Print("Thank-you toasts " .. (s.thankToasts and "on" or "off"))
    else
        return false
    end
    return true
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(self, event, ...)
    if event == "CHAT_MSG_ADDON" then
        OnAddonMessage(...)
    elseif event == "CHAT_MSG_TEXT_EMOTE" then
        local text, sender = ...
        OnTextEmote(text, sender)
    elseif event == "UNIT_AURA" then
        if (...) == "player" then ScanOwnBuffs() end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if #queue > 0 and not sending then sending = true; Pump() end
    elseif event == "PLAYER_LOGIN" then
        myClass = select(2, UnitClass("player"))
        DB()
        local register = (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or RegisterAddonMessagePrefix
        if register then pcall(register, PREFIX) end
        self:RegisterEvent("CHAT_MSG_ADDON")
        self:RegisterEvent("CHAT_MSG_TEXT_EMOTE")
        self:RegisterEvent("PLAYER_REGEN_ENABLED")
        self:RegisterEvent("UNIT_AURA")
        ScanOwnBuffs()   -- seed with what you already have, no toasts
    end
end)

-- Previews for the settings window (nothing counted, nothing sent).
function Comm.PreviewToast(withMilestone)
    local id = 5697
    local name = "Facelock"
    local spell = (ns.SpellName and ns.SpellName(id)) or "Unending Breath"
    local preview = true
    if withMilestone then
        preview = {
            line = ("100th %s from them!"):format(spell),
            whisper = C.milestoneWhisper:format(name, "100th", spell),
            say = C.milestoneSay:format(name, spell, "100th"),
        }
    end
    ShowToast(name, id, "breath", "WARLOCK", preview)
end

function Comm.PreviewThanks()
    local info = ns.EffectInfo and (ns.EffectInfo.kings or ns.EffectInfo.fortitude or ns.EffectInfo.wild)
    Celebrate({ name = "Facelock", sender = "Facelock", class = "WARRIOR", icon = info and info.icon,
        spell = info and info.label or "Kings", bonus = C.thanksBonus or 5,
        count = DB().thanksReceived + 1, preview = true })
end
