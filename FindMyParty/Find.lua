-- The Find button on Blizzard's party frames: one click targets that party
-- member, puts a star over them and pings them, so you can see where they stand.
--
-- An addon may not target anyone itself (TargetUnit is protected). A click on
-- a secure button may: SecureActionButtonTemplate with type "macro" runs its
-- "macrotext" the way a macro would (SecureTemplates.lua, C_Macro.RunMacroText).
-- The text is:
--     /cleartarget
--     /targetexact Name                (see Find.Macro for surnames)
--     /tm [@target,exists] !1          (the star; "!" never takes a star off)
--     /ping [@target,exists] 3         (On My Way; a number, so it works in every language)
-- The target is cleared first, so when they aren't in sight nobody else gets
-- the star or the ping. /targetexact only finds someone the game has in sight.
--
-- What the game allows, and how this file follows it:
--   * One click, one ping. C_Ping.SendMacroPing needs a real click or key
--     press, so nothing here pings again from a timer.
--   * The button acts when the mouse button is let go (useOnKeyDown false,
--     LeftButtonUp only), so PostClick runs after the macro and can see who
--     ended up targeted.
--   * In combat the game locks secure buttons and the frames that hold them.
--     Each button sits in a small frame of its own, and is only made, shown,
--     hidden or given a new name out of combat; Core refreshes everything when
--     combat ends. Clicking it in combat is fine.
--   * /ping hands nothing back. When the game refuses a ping it fires
--     PING_SYSTEM_ERROR with the reason (Blizzard_PingManager.lua), during the
--     click or a moment after; one within ERROR_SECONDS of a click belongs to
--     that click. C_Ping.GetCooldownInfo says how long the ping cooldown runs.
local _, ns = ...

local Find = {}
ns.Find = Find

local MARK = 1           -- the star
local PING = "3"         -- /ping's "On My Way"
local ERROR_SECONDS = 2
local STATUS_SECONDS = 6 -- how long "Pinged" and the like stay beside the button

local made = 0
local clicked            -- the button clicked last
local inClick = false    -- true between its PreClick and PostClick

-- The slash commands a Find button runs for this person. Forever has
-- surnames: UnitName gives name, surname; the name plate reads "Pub Axe" and a
-- whisper "Pub-Axe". Which form /targetexact takes isn't known, so someone
-- with a surname is tried as "Pub Axe", then "Pub-Axe", then "Pub", each
-- later try only when nothing is targeted yet.
function Find.Macro(name, surname, mark)
    local lines = { "/cleartarget" }
    if surname and surname ~= "" then
        lines[#lines + 1] = "/targetexact " .. name .. " " .. surname
        lines[#lines + 1] = "/targetexact [noexists] " .. name .. "-" .. surname
        lines[#lines + 1] = "/targetexact [noexists] " .. name
    else
        lines[#lines + 1] = "/targetexact " .. name
    end
    if mark then lines[#lines + 1] = "/tm [@target,exists] !" .. MARK end
    lines[#lines + 1] = "/ping [@target,exists] " .. PING
    return table.concat(lines, "\n")
end

-- A short line beside the button that goes away by itself.
local function SetStatus(button, text, r, g, b)
    button.statusText:SetText(text or "")
    if text then button.statusText:SetTextColor(r, g, b) end
    button.statusId = (button.statusId or 0) + 1
    local id = button.statusId
    if text then
        C_Timer.After(STATUS_SECONDS, function()
            if button.statusId == id then button.statusText:SetText("") end
        end)
    end
end

-- Is the person this button is for the one now targeted?
local function TargetIsTheirs(button)
    local exists = UnitExists("target")
    if not ns.Readable(exists) or not exists then return false end
    if button.unit then
        local same = UnitIsUnit("target", button.unit)
        if ns.Readable(same) and same then return true end
    end
    local name = UnitName("target")
    -- The game is hiding the name: /targetexact picked them by name, so trust it.
    if not ns.Readable(name) then return true end
    return name == button.name
end

local function ShowRefused(button)
    local reason = button.pingError ~= "" and (": " .. button.pingError) or "."
    local wait = button.pingRetry and math.ceil(button.pingRetry - GetTime()) or 0
    SetStatus(button, "Targeted, but the ping was refused" .. reason
        .. (wait > 0 and (" Try again in " .. wait .. "s.") or ""), 1, 0.82, 0.25)
end

local function ShowTooltip(button)
    if not button.name then return end
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Find " .. button.name)
    GameTooltip:AddLine("Targets " .. button.name
        .. (ns.db.find.mark and ", puts a star over them" or "")
        .. " and pings them, so you can see where they are. They have to be close enough to be in sight.",
        1, 1, 1, true)
    GameTooltip:AddLine("Click again to ping again: each ping needs its own click.", 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
end

-- Makes the button for one of Blizzard's party member frames. Out of combat only.
function Find:CreateButton(memberFrame)
    made = made + 1

    -- The secure button gets a small frame of its own: whatever holds or is
    -- anchored to a secure button is locked in combat along with it.
    local holder = CreateFrame("Frame", nil, memberFrame)
    holder:SetSize(44, 18)
    holder:SetFrameLevel(memberFrame:GetFrameLevel() + 10)
    -- Beneath the arrow checkbox, which sits just right of the health bar.
    holder:SetPoint("TOPLEFT", memberFrame, "RIGHT", 4, -4)
    holder:Hide()

    local button = CreateFrame("Button", "FindMyPartyFindButton" .. made, holder,
        "SecureActionButtonTemplate,UIPanelButtonTemplate")
    button:SetAllPoints(holder)
    button:SetText("Find")
    button:RegisterForClicks("LeftButtonUp")
    button:SetAttribute("type", "macro")
    button:SetAttribute("useOnKeyDown", false)
    button.holder = holder

    -- The status line is plain text in a plain frame, so it can change in combat.
    local status = CreateFrame("Frame", nil, memberFrame)
    status:SetSize(1, 18)
    status:SetFrameLevel(memberFrame:GetFrameLevel() + 10)
    status:SetPoint("TOPLEFT", memberFrame, "RIGHT", 52, -4)
    button.statusText = status:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button.statusText:SetPoint("LEFT", status, "LEFT", 0, 0)

    button:SetScript("PreClick", function(self)
        self.pingError, self.pingRetry = nil, nil
        clicked, inClick = self, true
        self.clickedAt = GetTime()
    end)
    button:SetScript("PostClick", function(self)
        inClick = false
        if not self.name then return end
        if not TargetIsTheirs(self) then
            self.pingError, self.pingRetry = nil, nil
            SetStatus(self, "Not in sight", 1, 0.5, 0.25)
            ns.Print(self.name .. " isn't in sight. Find only reaches someone near enough for the game to show them.")
        elseif self.pingError then
            ShowRefused(self)
        else
            SetStatus(self, "Pinged", 0.25, 1, 0.25)
        end
    end)
    button:SetScript("OnEnter", ShowTooltip)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return button
end

-- Points a button at a party member (or at nobody: name nil), and shows or
-- hides it. Out of combat only; the caller checks.
function Find:SetButton(button, unit, name, surname)
    button.unit, button.name = unit, name
    local text = name and Find.Macro(name, surname, ns.db.find.mark) or nil
    if button.macro ~= text then
        button.macro = text
        button:SetAttribute("macrotext", text)
        SetStatus(button, nil)
    end
    button.holder:SetShown(name ~= nil)
end

-- The game refused a ping: its reason, for the button that was just clicked.
local events = CreateFrame("Frame")
events:RegisterEvent("PING_SYSTEM_ERROR")
events:SetScript("OnEvent", function(_, _, err)
    local button = clicked
    if not button or not button.clickedAt or GetTime() - button.clickedAt > ERROR_SECONDS then return end
    button.pingError = (ns.Readable(err) and type(err) == "string") and err or ""
    local cd = C_Ping and C_Ping.GetCooldownInfo and C_Ping.GetCooldownInfo()
    local endMs = type(cd) == "table" and cd.endTimeMs or nil
    if ns.Readable(endMs) and type(endMs) == "number" and endMs / 1000 > GetTime() then
        button.pingRetry = endMs / 1000
    end
    -- During the click PostClick shows it; one that comes a moment after is shown here.
    if not inClick and button.name and TargetIsTheirs(button) then ShowRefused(button) end
end)
