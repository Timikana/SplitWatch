local addonName, SplitW = ...
_G[addonName] = SplitW

-- WoW Forever runs on the retail engine but reports its own project id.
SplitW.IS_FOREVER = WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
SplitW.IS_CLASSIC = WOW_PROJECT_ID ~= nil and WOW_PROJECT_ID ~= WOW_PROJECT_MAINLINE
    and not SplitW.IS_FOREVER

-- ============================================================
-- DEFAULTS
-- ============================================================
SplitW.Defaults = {
    -- General
    minimapHidden = false,
    showOnApply   = true,   -- print A/B summary to chat on Apply
    confirmApply  = true,   -- ask confirmation before mass SetRaidSubgroup

    -- Algorithm
    weightMin     = 1,
    weightMax     = 100,
    weightDefault = 50,
    -- AUTO | DETAILS | RECOUNT | SKADA | BLIZZARD | ILVL | MANUAL.
    -- See DPSSource:Resolve for what AUTO picks.
    dpsSource     = "BLIZZARD",
    -- After each fight, offer to recompute with the new numbers (never does it).
    autoRefresh   = false,

    -- Per-player manual weights: { ["Name"] = 50, ... }
    weights       = {},

    -- Constraints applied AFTER the score-based snake distribution. Each
    -- toggle independently enforces that both teams satisfy the rule. See
    -- Splitter.lua CONSTRAINTS for the class lists.
    constraintBR        = true,   -- ≥1 battle-rez per team (Druid/DK/Warlock)
    constraintLust      = true,   -- ≥1 lust-giver per team (Shaman/Mage/Hunter/Evoker)
    constraintMR        = false,  -- equalise melee/ranged ratio between teams
    constraintMassDisp  = false,  -- ≥1 Priest per team (Mass Dispel)
    constraintDecurse   = false,  -- ≥1 decurser per team (Mage/Druid/Shaman)
    constraintExternal  = false,  -- ≥1 healer with an external cooldown per team
    constraintSoak      = false,  -- ≥1 immunity class per team

    -- Manual locks: { ["PlayerName"] = "A" | "B" } — locked players are placed
    -- on their team before snake distribution and excluded from all swaps.
    lockedTeams         = {},

    -- Broadcast: after a successful Apply, post the team rosters to chat.
    broadcastOnApply    = false,
    broadcastChannel    = "RAID",  -- RAID | RAID_WARNING | PARTY | SAY

    -- When OFF (default): a manual swap (Aperçu 2-click) just exchanges the
    -- two clicked players and locks them. When ON: the swap kicks off a full
    -- recompute so the rest of the raid is re-snake-distributed against the
    -- new locks. RL choice — most prefer the OFF behaviour because they
    -- expect their click to move only those two players.
    autoRebalanceAfterSwap = false,

    -- Test-mode roster size (10-40). Roster:Scan slices the test pools to
    -- this count using realistic tank/healer/DPS ratios.
    testRosterSize         = 20,

    -- Named presets: { ["Spirit Kings"] = { config = {...}, locks = {...} } }
    presets             = {},

    -- Last computed split (preview cache)
    lastSplit     = nil,

    -- Panel state
    panelPoint    = nil,   -- { point, relPoint, x, y }
    panelWidth    = 720,
    panelHeight   = 540,
}

-- ============================================================
-- LOCALIZATION (fallback returns the key)
-- ============================================================
SplitW.L = setmetatable({}, { __index = function(_, k) return k end })
local L = SplitW.L

-- ============================================================
-- DB / PROFILES
-- ============================================================
function SplitW:GetCharKey()
    return (UnitName("player") or "?") .. " - " .. (GetRealmName() or "?")
end

local function seedDefaults(target)
    for k, v in pairs(SplitW.Defaults) do
        if target[k] == nil then
            if type(v) == "table" then
                local c = {}
                for kk, vv in pairs(v) do c[kk] = vv end
                target[k] = c
            else
                target[k] = v
            end
        end
    end
end

-- Up to v0.3.5 "DETAILS" was the default source and got written into every
-- profile and preset, so a saved "DETAILS" says nothing about the user's choice.
-- Runs once per account: picking Details! again afterwards sticks.
local DB_VERSION = 2

local function migrateDefaultSource()
    local function move(t)
        if type(t) == "table" and (t.dpsSource == "DETAILS" or t.dpsSource == "AUTO") then
            t.dpsSource = SplitW.Defaults.dpsSource
        end
    end
    for _, profile in pairs(SplitWatchDB.profiles) do
        move(profile)
        for _, preset in pairs(profile.presets or {}) do move(preset.config) end
    end
end

local function ensureProfilesDB()
    SplitWatchDB = SplitWatchDB or {}
    if not SplitWatchDB.profiles then
        SplitWatchDB.profiles = { Default = {} }
        SplitWatchDB.charBindings = {}
        SplitWatchDB.version = DB_VERSION
    end
    if (SplitWatchDB.version or 1) < DB_VERSION then
        migrateDefaultSource()
        SplitWatchDB.version = DB_VERSION
    end
    SplitWatchDB.profiles.Default = SplitWatchDB.profiles.Default or {}
    SplitWatchDB.charBindings = SplitWatchDB.charBindings or {}
    SplitWatchDB.minimap = SplitWatchDB.minimap or { hide = false }
    SplitWatchDB.seenFeatures = SplitWatchDB.seenFeatures or {}
end

function SplitW:GetActiveProfileName()
    ensureProfilesDB()
    local key = SplitW:GetCharKey()
    local n = SplitWatchDB.charBindings[key]
    if n and SplitWatchDB.profiles[n] then return n end
    SplitWatchDB.charBindings[key] = "Default"
    return "Default"
end

function SplitW:GetDB()
    ensureProfilesDB()
    local p = SplitWatchDB.profiles[SplitW:GetActiveProfileName()]
    seedDefaults(p)
    return p
end

local function deepCopy(t)
    if type(t) ~= "table" then return t end
    local c = {}
    for k, v in pairs(t) do c[k] = deepCopy(v) end
    return c
end

function SplitW:SetActiveProfile(name)
    ensureProfilesDB()
    if not SplitWatchDB.profiles[name] then return false end
    SplitWatchDB.charBindings[SplitW:GetCharKey()] = name
    if SplitW.RefreshAll then SplitW:RefreshAll() end
    return true
end

function SplitW:CreateProfile(newName, copyFromName)
    ensureProfilesDB()
    if not newName or newName == "" or SplitWatchDB.profiles[newName] then return false end
    local source = SplitWatchDB.profiles[copyFromName or SplitW:GetActiveProfileName()]
    SplitWatchDB.profiles[newName] = source and deepCopy(source) or {}
    return true
end

function SplitW:ResetProfile(name)
    ensureProfilesDB()
    if not SplitWatchDB.profiles[name] then return false end
    SplitWatchDB.profiles[name] = {}
    return true
end

function SplitW:DeleteProfile(name)
    ensureProfilesDB()
    if name == "Default" then return false, "cannot delete Default" end
    if not SplitWatchDB.profiles[name] then return false end
    SplitWatchDB.profiles[name] = nil
    for k, v in pairs(SplitWatchDB.charBindings) do
        if v == name then SplitWatchDB.charBindings[k] = "Default" end
    end
    return true
end

function SplitW:ListProfiles()
    ensureProfilesDB()
    local list = {}
    for n in pairs(SplitWatchDB.profiles) do list[#list + 1] = n end
    table.sort(list, function(a, b)
        if a == "Default" then return true end
        if b == "Default" then return false end
        return a:lower() < b:lower()
    end)
    return list
end

-- ============================================================
-- WEIGHTS API (manual mode helper)
-- ============================================================
function SplitW:GetWeight(name)
    if not name then return nil end
    local db = SplitW:GetDB()
    return db.weights[name]
end

function SplitW:SetWeight(name, value)
    if not name then return end
    local db = SplitW:GetDB()
    value = tonumber(value)
    if value then
        if value < db.weightMin then value = db.weightMin
        elseif value > db.weightMax then value = db.weightMax end
        db.weights[name] = math.floor(value + 0.5)
    end
end

-- Gives every entry the scores the split uses: entry.dmgScore and
-- entry.healScore. Players the source knows get their live number. The others
-- get the average of the known ones, scaled by their manual weight: a raw
-- weight of 50 next to a 2M DPS would count as zero.
-- Returns true when the source knows nobody in this raid.
function SplitW:AssignScores(roster)
    local db = SplitW:GetDB()
    local source = SplitW.DPSSource
    local live = source and source:Resolve() ~= "MANUAL"
    local default = db.weightDefault or 50
    local anyKnown = false

    local function assign(list, field, getter)
        local sum, known = 0, 0
        for _, e in ipairs(list) do
            e[field] = live and source[getter](source, e.name) or nil
            if e[field] then sum, known = sum + e[field], known + 1 end
        end
        if known > 0 then anyKnown = true end
        for _, e in ipairs(list) do
            if not e[field] then
                local weight = self:GetWeight(e.name) or default
                e[field] = known > 0 and (sum / known) * (weight / default) or weight
            end
        end
    end
    assign(roster.healers, "healScore", "GetHPS")
    assign(roster.dps,     "dmgScore",  "GetDPS")
    return live and not anyKnown and roster.raid > 0 and not SplitW.Roster:IsTestMode()
end

-- Computes a split from the current roster and makes it the proposed one.
function SplitW:ComputeSplit()
    if SplitW.DPSSource then SplitW.DPSSource:Invalidate() end
    local split = SplitW.Splitter:Compute(SplitW.Roster:Scan())
    SplitW:GetDB().lastSplit = split
    SplitW._rosterDirty, SplitW._dataDirty = false, false
    SplitW:UpdateBroker()
    return split
end

-- ============================================================
-- LOCKS API — pin a player to a specific team before the split is computed.
-- ============================================================
function SplitW:GetLock(name)
    if not name then return nil end
    local locks = SplitW:GetDB().lockedTeams
    return locks and locks[name]
end

function SplitW:SetLock(name, team)
    if not name then return end
    local db = SplitW:GetDB()
    db.lockedTeams = db.lockedTeams or {}
    if team == "A" or team == "B" then
        db.lockedTeams[name] = team
    else
        db.lockedTeams[name] = nil
    end
end

function SplitW:ClearLocks()
    SplitW:GetDB().lockedTeams = {}
end

function SplitW:CountLocks()
    local n = 0
    for _ in pairs(SplitW:GetDB().lockedTeams or {}) do n = n + 1 end
    return n
end

-- ============================================================
-- PRESETS API — save/load named configurations (constraints + locks + source).
-- ============================================================
local PRESET_KEYS = {
    "constraintBR", "constraintLust", "constraintMR",
    "constraintMassDisp", "constraintDecurse",
    "constraintExternal", "constraintSoak",
    "dpsSource",
}

function SplitW:SavePreset(name)
    if not name or name == "" then return false, "missing name" end
    local db = SplitW:GetDB()
    db.presets = db.presets or {}
    local snapshot = { config = {}, locks = {} }
    for _, k in ipairs(PRESET_KEYS) do
        snapshot.config[k] = db[k]
    end
    for k, v in pairs(db.lockedTeams or {}) do snapshot.locks[k] = v end
    db.presets[name] = snapshot
    return true
end

function SplitW:LoadPreset(name)
    local db = SplitW:GetDB()
    local p = db.presets and db.presets[name]
    if not p then return false, "preset not found" end
    for k, v in pairs(p.config or {}) do db[k] = v end
    db.lockedTeams = {}
    for k, v in pairs(p.locks or {}) do db.lockedTeams[k] = v end
    return true
end

function SplitW:DeletePreset(name)
    local db = SplitW:GetDB()
    if db.presets and db.presets[name] then
        db.presets[name] = nil
        return true
    end
    return false
end

function SplitW:ListPresets()
    local out = {}
    for n in pairs(SplitW:GetDB().presets or {}) do out[#out + 1] = n end
    table.sort(out)
    return out
end

-- ============================================================
-- BUILT-IN PRESETS — known split-mechanic fights, ready-to-load.
-- Constraints tuned to what each fight typically demands. RL can edit /
-- delete after import; they're imported as regular user presets.
-- ============================================================
SplitW.BUILTIN_PRESETS = {
    ["Spirit Kings (MoP)"] = {
        config = {
            constraintBR       = true,
            constraintLust     = true,
            constraintMR       = true,    -- Pinning Spear melee dispatch + Volley ranged
            constraintMassDisp = true,    -- Maddened Shroud + Pillage stacks
            constraintDecurse  = false,
            constraintExternal = true,    -- tanks eat heavy melee + Cobalt Mine soaks
            constraintSoak     = false,
        },
        locks = {},
    },
    ["Lei Shen (MoP)"] = {
        config = {
            constraintBR       = true,
            constraintLust     = true,
            constraintMR       = true,    -- Static Shock chains target ranged
            constraintMassDisp = false,
            constraintDecurse  = false,
            constraintExternal = true,
            constraintSoak     = true,    -- Ball Lightning soaks need immunities
        },
        locks = {},
    },
    ["Council of Elders (MoP)"] = {
        config = {
            constraintBR       = true,
            constraintLust     = true,
            constraintMR       = false,
            constraintMassDisp = false,
            constraintDecurse  = true,    -- Frostbite + Bone Spike de-curse
            constraintExternal = true,
            constraintSoak     = false,
        },
        locks = {},
    },
    ["Conclave of Wind"] = {
        config = {
            constraintBR       = true,
            constraintLust     = true,
            constraintMR       = true,    -- platforms favour ranged sticky positioning
            constraintMassDisp = false,
            constraintDecurse  = false,
            constraintExternal = true,
            constraintSoak     = false,
        },
        locks = {},
    },
}

-- Copy every built-in preset into db.presets, overwriting any existing user
-- preset with the same name. RL can then edit or delete them like normal.
function SplitW:RestoreBuiltinPresets()
    local db = SplitW:GetDB()
    db.presets = db.presets or {}
    local n = 0
    for name, payload in pairs(SplitW.BUILTIN_PRESETS) do
        local snapshot = { config = {}, locks = {} }
        for k, v in pairs(payload.config or {}) do snapshot.config[k] = v end
        for k, v in pairs(payload.locks  or {}) do snapshot.locks[k]  = v end
        db.presets[name] = snapshot
        n = n + 1
    end
    return n
end

-- ============================================================
-- SLASH COMMAND
-- ============================================================
SLASH_SPLITWATCH1 = "/splitw"
SLASH_SPLITWATCH2 = "/splitwatch"
SlashCmdList["SPLITWATCH"] = function(msg)
    -- Only the command word is lowercased: player and preset names keep their case.
    msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local cmd, arg = msg:match("^(%S+)%s*(.*)$")
    cmd = cmd and cmd:lower()
    if not cmd or cmd == "config" or cmd == "options" then
        if SplitW.ToggleOptions then SplitW:ToggleOptions() end
        return
    end
    if cmd == "preview" then
        SplitW:ShowPreview()
    elseif cmd == "apply" then
        SplitW.Apply:Request()
    elseif cmd == "test" then
        local on = arg:lower() ~= "off"
        SplitW.Roster:SetTestMode(on)
        if on then SplitW:ComputeSplit() end
        if SplitW.RefreshAll then SplitW:RefreshAll() end
        print("|cffffd100SplitWatch:|r " .. (on
            and format(L["Test mode ON (%d simulated)"], SplitW.Roster:GetTestSize())
            or L["test mode off"]))
    elseif cmd == "preset" then
        local sub, rest = arg:match("^(%S+)%s*(.*)$")
        sub = sub and sub:lower()
        if sub == "save" and rest and rest ~= "" then
            if SplitW:SavePreset(rest) then
                print("|cffffd100SplitWatch:|r " .. format(L["preset saved: %s"], rest))
            end
        elseif sub == "load" and rest and rest ~= "" then
            local ok, err = SplitW:LoadPreset(rest)
            if ok then
                print("|cffffd100SplitWatch:|r " .. format(L["preset loaded: %s"], rest))
                if SplitW.RefreshAll then SplitW:RefreshAll() end
            else
                print("|cffff5555SplitWatch:|r " .. (err or "?"))
            end
        elseif sub == "delete" and rest and rest ~= "" then
            if SplitW:DeletePreset(rest) then
                print("|cffffd100SplitWatch:|r " .. format(L["preset deleted: %s"], rest))
            end
        elseif sub == "list" or sub == nil or sub == "" then
            local list = SplitW:ListPresets()
            if #list == 0 then
                print("|cffffd100SplitWatch:|r " .. L["no presets saved"])
            else
                print("|cffffd100SplitWatch:|r " .. L["presets:"] .. " " .. table.concat(list, ", "))
            end
        else
            print("|cffffd100SplitWatch:|r " .. L["usage: /splitw preset save|load|delete <name> | list"])
        end
    elseif cmd == "lock" then
        local subname, team = arg:match("^(%S+)%s*(.*)$")
        team = team and team:upper() or ""
        if subname and subname:lower() == "clear" and team == "" then
            StaticPopup_Show("SPLITWATCH_CONFIRM_CLEAR_LOCKS")
        elseif subname and (team == "A" or team == "B" or team == "" or team == "FREE") then
            local lock = (team == "A" or team == "B") and team or nil
            local name = SplitW.Roster:FindName(subname) or subname
            SplitW:SetLock(name, lock)
            if SplitW.RefreshAll then SplitW:RefreshAll() end
            print("|cffffd100SplitWatch:|r " .. (lock
                and format(L["locked %s → %s"], name, lock)
                or format(L["unlocked %s"], name)))
        else
            print("|cffffd100SplitWatch:|r " .. L["usage: /splitw lock <name> A|B|free  |  /splitw lock clear"])
        end
    elseif cmd == "dps" or cmd == "debug" then
        -- Dump what the active source returns + how it matches the roster.
        -- Useful when DPS/HPS values don't show up in the preview as expected.
        SplitW.DPSSource:Invalidate()
        SplitW.DPSSource._lastError = nil
        print(string.format("|cffffd100SplitWatch debug:|r chosen=%s used=%s blizzard=%s locked=%s",
            tostring(SplitW:GetDB().dpsSource), SplitW.DPSSource:Resolve(),
            tostring(SplitW.DPSSource:IsAvailable("BLIZZARD")),
            tostring(SplitW.DPSSource._blizzardLocked)))
        local list = SplitW.DPSSource and SplitW.DPSSource:ListActors() or {}
        print(string.format("  ListActors → %d actors:", #list))
        for i, a in ipairs(list) do
            print(string.format("    %d. name=%s class=%s dps=%s hps=%s",
                i, tostring(a.name), tostring(a.class), tostring(a.dps), tostring(a.hps)))
            if i >= 20 then print("    ..."); break end
        end
        if SplitW.DPSSource._lastError then
            print("  error: " .. tostring(SplitW.DPSSource._lastError))
        end
        local roster = SplitW.Roster:Scan()
        print(string.format("  Roster (%d members):", roster.raid))
        for _, e in ipairs(roster.tanks)   do
            print(string.format("    TANK   %s  DPS=%s HPS=%s",
                e.name, tostring(SplitW.DPSSource:GetDPS(e.name)),
                tostring(SplitW.DPSSource:GetHPS(e.name))))
        end
        for _, e in ipairs(roster.healers) do
            print(string.format("    HEALER %s  DPS=%s HPS=%s",
                e.name, tostring(SplitW.DPSSource:GetDPS(e.name)),
                tostring(SplitW.DPSSource:GetHPS(e.name))))
        end
        for _, e in ipairs(roster.dps) do
            print(string.format("    DPS    %s  DPS=%s HPS=%s",
                e.name, tostring(SplitW.DPSSource:GetDPS(e.name)),
                tostring(SplitW.DPSSource:GetHPS(e.name))))
        end
    elseif cmd == "reset" then
        StaticPopup_Show("SPLITWATCH_CONFIRM_RESET_ALL")
    else
        print("|cffffd100SplitWatch:|r " .. L["commands:"])
        print("  /splitw            - " .. L["open options"])
        print("  /splitw preview    - " .. L["compute and show split preview"])
        print("  /splitw apply      - " .. L["apply the current split via SetRaidSubgroup"])
        print("  /splitw test [off] - " .. L["toggle a simulated raid"])
        print("  /splitw lock <name> A|B|free  - " .. L["pin a player to a team"])
        print("  /splitw preset save|load|delete <name> | list - " .. L["manage saved presets"])
        print("  /splitw dps        - " .. L["show what the DPS source returns"])
        print("  /splitw reset      - " .. L["reset all settings + reload"])
    end
end

-- ============================================================
-- BROKER (LibDataBroker) + MINIMAP ICON (LibDBIcon)
-- One data object feeds every place: the minimap button, the broker bars
-- (their text shows the current split), and the game's own addon menu on the
-- clients that have one (retail, Forever).
-- ============================================================
local broker

-- "A 10 / B 10", in orange when the raid changed since the compute.
local function brokerText()
    local split = SplitW:GetDB().lastSplit
    if not split then return L["no split"] end
    local text = format("A %d / B %d", #split.teamA, #split.teamB)
    if SplitW._rosterDirty or SplitW._dataDirty then
        text = "|cffff8855" .. text .. "|r"
    end
    return text
end

function SplitW:UpdateBroker()
    if broker then broker.text = brokerText() end
end

local function brokerTooltip(tip)
    tip:AddLine("|cffffd100SplitWatch|r")
    tip:AddLine(L["Proposed split"] .. ": " .. brokerText(), 1, 1, 1)
    if SplitW._rosterDirty then
        tip:AddLine(L["Roster changed since last compute."], 1, 0.53, 0.33)
    elseif SplitW._dataDirty then
        tip:AddLine(L["New fight data since last compute."], 1, 0.53, 0.33)
    end
    tip:AddLine(L["Active source"] .. ": " .. SplitW.DPSSource:ActiveSourceLabel(), 1, 1, 1)
    tip:AddLine(" ")
    tip:AddLine("|cffaaaaaa" .. L["left-click: options"] .. "|r")
    tip:AddLine("|cffaaaaaa" .. L["shift + left-click: compute and preview"] .. "|r")
    tip:AddLine("|cffaaaaaa" .. L["right-click: apply current split"] .. "|r")
end

function SplitW:RegisterMinimapIcon()
    if broker then return end
    local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
    if not LDB then return end
    broker = LDB:NewDataObject("SplitWatch", {
        type  = "data source",
        label = "SplitWatch",
        text  = brokerText(),
        icon  = "Interface\\AddOns\\SplitWatch\\Media\\logo.tga",
        OnClick = function(_, button)
            if button == "RightButton" then
                SplitW.Apply:Request()
            elseif IsShiftKeyDown() then
                SplitW:ShowPreview()
            else
                SplitW:ToggleOptions()
            end
        end,
        OnTooltipShow = brokerTooltip,
    })
    local Icon = LibStub("LibDBIcon-1.0", true)
    if Icon and broker then
        local settings = SplitWatchDB.minimap
        if settings.showInCompartment == nil then settings.showInCompartment = true end
        Icon:Register("SplitWatch", broker, settings)
    end
end

function SplitW:ToggleMinimapIcon(show)
    SplitWatchDB.minimap = SplitWatchDB.minimap or { hide = false }
    SplitWatchDB.minimap.hide = not show
    local Icon = LibStub and LibStub("LibDBIcon-1.0", true)
    if Icon then
        if show then Icon:Show("SplitWatch") else Icon:Hide("SplitWatch") end
    end
end

-- ============================================================
-- INIT
-- ============================================================
local init = CreateFrame("Frame")
init:RegisterEvent("PLAYER_LOGIN")
init:RegisterEvent("PLAYER_REGEN_ENABLED")
init:RegisterEvent("GROUP_ROSTER_UPDATE")
init:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        SplitW:GetDB()
        -- lastSplit (proposed) is runtime state — wipe any value persisted
        -- from a previous session (otherwise stale test-roster splits would
        -- render after /reload while Roster._testMode is back to its file-
        -- load default of false, giving the impression test mode is on).
        SplitW:GetDB().lastSplit = nil
        if SplitW.RegisterMinimapIcon then SplitW:RegisterMinimapIcon() end
        if SplitW.RegisterBlizzardSettings then SplitW:RegisterBlizzardSettings() end
        local v = C_AddOns and C_AddOns.GetAddOnMetadata(addonName, "Version") or "?"
        print(format(L["|cffffd100SplitWatch|r v%s loaded — type |cffffff00/splitw|r for options"], v))
    elseif event == "PLAYER_REGEN_ENABLED" then
        SplitW.Apply:OnCombatEnd()
        -- The meters close their last segment just after combat ends.
        C_Timer.After(1, function()
            SplitW.DPSSource:Invalidate()
            local db = SplitW:GetDB()
            if db.autoRefresh and db.lastSplit then SplitW._dataDirty = true end
            SplitW:UpdateBroker()
            if SplitW.RefreshAll then SplitW:RefreshAll() end
        end)
    elseif event == "GROUP_ROSTER_UPDATE" then
        -- Flag the split as outdated when someone joined, left or changed role.
        -- Moves between subgroups (our own Apply included) don't count. The
        -- raid leader decides when to recompute.
        local split = SplitW:GetDB().lastSplit
        if split then
            SplitW._rosterDirty = split.signature
                ~= SplitW.Roster:Signature(SplitW.Roster:Scan())
            SplitW:UpdateBroker()
        end
        if SplitW.RefreshAll then SplitW:RefreshAll() end
    end
end)
