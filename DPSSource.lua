local addonName, SplitW = ...
local L = SplitW.L

SplitW.DPSSource = SplitW.DPSSource or {}
local DPSSource = SplitW.DPSSource

local ipairs, pairs, type, tonumber = ipairs, pairs, type, tonumber
local GetTime = GetTime

-- ============================================================
-- SOURCES
-- Every source is a lister: a function returning an array of
--   { name = "Bob-Realm", class = "MAGE" | nil, dps = N | nil, hps = N | nil }
-- GetDPS / GetHPS / ListActors all read the same cached list, so the preview,
-- the debug command and the split always agree on the numbers.
-- ============================================================
local LISTERS = {}

-- Preference order when the user picks "Automatic", or picked a source that
-- isn't available on this client.
local AUTO_ORDER = { "BLIZZARD", "DETAILS", "RECOUNT", "SKADA" }

-- ============================================================
-- VALUE GUARDS
-- On the Midnight engine (retail 12.x, WoW Forever) combat numbers can be
-- secret while a fight is running: comparing or dividing them raises an error.
-- ============================================================
local function isSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

local function safeNumber(v)
    if v == nil or isSecret(v) then return nil end
    v = tonumber(v)
    return v and v > 0 and v or nil
end

local function safeString(v)
    if v == nil or isSecret(v) or type(v) ~= "string" or v == "" then return nil end
    return v
end

-- ============================================================
-- NAMES
-- GetRaidRosterInfo returns "Name" for our own realm and "Name-Realm" for the
-- others. Meters may store either form for the same player.
-- ============================================================
local function shortName(n) return n:match("^([^-]+)") or n end

local function fullName(n)
    if n:find("-", 1, true) then return n end
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
    return realm and (n .. "-" .. realm) or n
end

local function unitFullName(unit)
    local name, realm = UnitName(unit)
    name = safeString(name)
    if not name then return nil end
    realm = safeString(realm)
    return realm and (name .. "-" .. realm) or fullName(name)
end

-- ============================================================
-- BLIZZARD BUILT-IN METER (C_DamageMeter): no addon needed.
-- ============================================================
local blizzardSnapshot = {}      -- last readable list, used while values are secret
DPSSource._blizzardLocked = false

local function readBlizzardSession(sessionType, meterType)
    local ok, session = pcall(C_DamageMeter.GetCombatSessionFromType, sessionType, meterType)
    if not ok or isSecret(session) or type(session) ~= "table" then return {}, false end
    local sources = session.combatSources
    if isSecret(sources) then return {}, true end
    if type(sources) ~= "table" then return {}, false end
    local duration = safeNumber(session.durationSeconds)
    local rows, locked = {}, false
    for _, s in ipairs(sources) do
        if isSecret(s.name) or isSecret(s.amountPerSecond) or isSecret(s.totalAmount) then
            locked = true
        else
            local name  = safeString(s.name)
            local value = safeNumber(s.amountPerSecond)
            if not value and duration then
                local total = safeNumber(s.totalAmount)
                value = total and total / duration
            end
            if name and value then
                rows[#rows + 1] = { name = name, class = safeString(s.classFilename), value = value }
            end
        end
    end
    return rows, locked
end

function LISTERS.BLIZZARD()
    if not DPSSource:IsAvailable("BLIZZARD") then return {} end
    local types, sessions = Enum.DamageMeterType, Enum.DamageMeterSessionType
    -- Last fight first; the overall session when no fight is recorded yet.
    for _, sessionType in ipairs({ sessions.Current, sessions.Overall }) do
        local damage, lockedD  = readBlizzardSession(sessionType, types.DamageDone)
        local healing, lockedH = readBlizzardSession(sessionType, types.HealingDone)
        if lockedD or lockedH then
            DPSSource._blizzardLocked = true
            return blizzardSnapshot
        end
        if #damage > 0 or #healing > 0 then
            local seen, out = {}, {}
            local function merge(rows, key)
                for _, r in ipairs(rows) do
                    local rec = seen[r.name]
                    if not rec then
                        rec = { name = r.name, class = r.class }
                        seen[r.name] = rec
                        out[#out + 1] = rec
                    end
                    rec[key] = r.value
                end
            end
            merge(damage, "dps")
            merge(healing, "hps")
            DPSSource._blizzardLocked = false
            blizzardSnapshot = out
            return out
        end
    end
    DPSSource._blizzardLocked = false
    return {}
end

-- ============================================================
-- DETAILS! (container 1 = damage, 2 = healing)
-- ============================================================
local function detailsActors(combat, attr)
    if combat.GetActorList then
        local ok, list = pcall(combat.GetActorList, combat, attr)
        if ok and type(list) == "table" and #list > 0 then return list end
    end
    -- GetActorList can come back empty while the raw container holds actors.
    local container = combat[attr]
    local raw = type(container) == "table" and (container._ActorTable or container)
    local out = {}
    if type(raw) == "table" then
        for _, v in pairs(raw) do
            if type(v) == "table" and (v.nome or v.name) then out[#out + 1] = v end
        end
    end
    return out
end

local function detailsCombat()
    local Details = _G.Details or _G._detalhes
    if not Details then return nil end
    -- Recent segments first, then the overall one. Which of these is filled
    -- depends on the moment (just reloaded, in combat, after combat).
    local candidates = {
        function() return Details:GetCurrentCombat() end,
        function() return Details:GetCombat(1) end,
        function() return Details:GetCombat(2) end,
        function() return Details:GetCombat("overall") end,
        function() return Details.tabela_vigente end,
        function() return Details.tabela_overall end,
    }
    for _, getter in ipairs(candidates) do
        local ok, c = pcall(getter)
        if ok and type(c) == "table"
           and (#detailsActors(c, 1) > 0 or #detailsActors(c, 2) > 0) then
            return c
        end
    end
    return nil
end

function LISTERS.DETAILS()
    local combat = detailsCombat()
    if not combat then return {} end
    local elapsed
    if combat.GetCombatTime then
        local ok, t = pcall(combat.GetCombatTime, combat)
        elapsed = ok and safeNumber(t) or nil
    end
    local seen, out = {}, {}
    for attr, key in ipairs({ "dps", "hps" }) do
        for _, actor in ipairs(detailsActors(combat, attr)) do
            local name  = safeString(actor.nome) or safeString(actor.name)
            local total = safeNumber(actor.total)
            -- Names starting with "[" are Details' own aggregate rows.
            if name and total and not name:match("^%[") then
                local rec = seen[name]
                if not rec then
                    rec = { name = name, class = safeString(actor.classe) or safeString(actor.class) }
                    seen[name] = rec
                    out[#out + 1] = rec
                end
                rec[key] = total / math.max(1, elapsed or safeNumber(actor.tempo) or 1)
            end
        end
    end
    return out
end

-- ============================================================
-- RECOUNT: db2.combatants[name].Fights[<data set>]
-- ============================================================
local RECOUNT_NOT_PLAYER = { PET = true, MOB = true, HOSTILE = true, UNKNOWN = true, UNGROUPED = true }

function LISTERS.RECOUNT()
    local Recount = _G.Recount
    local combatants = Recount and Recount.db2 and Recount.db2.combatants
    if type(combatants) ~= "table" then return {} end
    local out = {}
    for _, set in ipairs({ "CurrentFightData", "LastFightData", "OverallData" }) do
        for name, c in pairs(combatants) do
            local fight = type(c) == "table" and type(c.Fights) == "table" and c.Fights[set]
            local active = type(fight) == "table" and safeNumber(fight.ActiveTime)
            if active and not RECOUNT_NOT_PLAYER[c.enClass or ""] then
                local damage, healing = safeNumber(fight.Damage), safeNumber(fight.Healing)
                if damage or healing then
                    out[#out + 1] = {
                        name  = safeString(c.Name) or name,
                        class = c.enClass,
                        dps   = damage and damage / active,
                        hps   = healing and healing / active,
                    }
                end
            end
        end
        if #out > 0 then return out end
    end
    return out
end

-- ============================================================
-- SKADA: older builds keep their own sets with a players array. Current
-- builds display Blizzard's meter, so we read that one directly.
-- ============================================================
function LISTERS.SKADA()
    local Skada = _G.Skada
    if not Skada then return {} end
    for _, set in ipairs({ Skada.current or false, Skada.last or false, Skada.total or false }) do
        if type(set) == "table" and type(set.players) == "table" then
            local out = {}
            for _, p in ipairs(set.players) do
                local time = safeNumber(p.time) or safeNumber(set.time) or 1
                local damage  = safeNumber(p.damage)  or safeNumber(p.damagedone)
                local healing = safeNumber(p.healing) or safeNumber(p.healingdone)
                if safeString(p.name) and (damage or healing) then
                    out[#out + 1] = {
                        name  = p.name,
                        class = p.class,
                        dps   = damage and damage / time,
                        hps   = healing and healing / time,
                    }
                end
            end
            if #out > 0 then return out end
        end
    end
    return LISTERS.BLIZZARD()
end

-- ============================================================
-- ITEM LEVEL (inspect)
-- One inspect at a time, ~28 yards. The item level is a single power number,
-- so it feeds both the DPS and the HPS score.
-- ============================================================
local ILVL_CACHE_TTL = 1800      -- a 40-man scan alone takes over a minute
local ilvlCache = {}             -- "Name-Realm" -> { ilvl, time, range, class }
local ilvlQueue = {}
local ilvlPending                -- GUID of the inspect we asked for
local ilvlTicket = 0             -- invalidates the timeout of a finished inspect

-- Spec → attack range, for the classes whose DPS specs differ. Any other spec
-- falls back to Splitter.CLASS_RANGE.
local SPEC_RANGE = {
    [102] = "RANGED", [103] = "MELEE",  [104] = "MELEE",    -- Druid
    [253] = "RANGED", [254] = "RANGED", [255] = "MELEE",    -- Hunter
    [262] = "RANGED", [263] = "MELEE",                      -- Shaman
    [577] = "MELEE",  [581] = "MELEE",  [1480] = "RANGED",  -- Demon Hunter
}

-- Average of the equipped items, for clients without GetInspectItemLevel.
local function ilvlFromItems(unit)
    local getLevel = C_Item and C_Item.GetDetailedItemLevelInfo
    if not getLevel or not GetInventoryItemLink then return nil end
    local total, mainHand, offHand = 0, nil, nil
    for slot = 1, 17 do
        if slot ~= 4 then        -- shirt
            local link = GetInventoryItemLink(unit, slot)
            local lvl = link and safeNumber((getLevel(link))) or nil
            if slot == 16 then mainHand = lvl elseif slot == 17 then offHand = lvl end
            total = total + (lvl or 0)
        end
    end
    -- A two-handed weapon counts for both hands.
    if mainHand and not offHand then total = total + mainHand end
    return total > 0 and total / 16 or nil
end

local function readIlvl(unit)
    if UnitIsUnit(unit, "player") and GetAverageItemLevel then
        local _, equipped = GetAverageItemLevel()
        if safeNumber(equipped) then return equipped end
    end
    if C_PaperDollInfo and C_PaperDollInfo.GetInspectItemLevel then
        local ok, v = pcall(C_PaperDollInfo.GetInspectItemLevel, unit)
        v = ok and safeNumber(v)
        if v then return v end
    end
    return ilvlFromItems(unit)
end

local function readRange(unit)
    if UnitIsUnit(unit, "player") then
        local ns = C_SpecializationInfo or {}
        local getIndex = ns.GetSpecialization or _G.GetSpecialization
        local getInfo  = ns.GetSpecializationInfo or _G.GetSpecializationInfo
        local index = getIndex and getIndex()
        local id = index and getInfo and getInfo(index)
        return id and SPEC_RANGE[id] or nil
    end
    local getSpec = (C_SpecializationInfo and C_SpecializationInfo.GetInspectSpecialization)
        or _G.GetInspectSpecialization
    if not getSpec then return nil end
    local ok, spec = pcall(getSpec, unit)
    return ok and not isSecret(spec) and SPEC_RANGE[spec] or nil
end

local function storeUnit(unit)
    local name = unitFullName(unit)
    if not name then return end
    local ilvl, range = readIlvl(unit), readRange(unit)
    if not ilvl and not range then return end
    local _, class = UnitClass(unit)
    ilvlCache[name] = { ilvl = ilvl, time = GetTime(), range = range, class = class }
    DPSSource:Invalidate()
end

local function processNextInspect()
    if ilvlPending then return end
    local unit = table.remove(ilvlQueue, 1)
    if not unit then
        if SplitW.RefreshAll then SplitW:RefreshAll() end
        return
    end
    local guid = UnitExists(unit) and CanInspect(unit) and UnitGUID(unit) or nil
    if not guid or isSecret(guid) then
        C_Timer.After(0.1, processNextInspect)
        return
    end
    ilvlPending = guid
    ilvlTicket = ilvlTicket + 1
    local ticket = ilvlTicket
    NotifyInspect(unit)
    -- INSPECT_READY never fires for a player who walks out of range.
    C_Timer.After(3, function()
        if ilvlPending and ticket == ilvlTicket then
            ilvlPending = nil
            processNextInspect()
        end
    end)
end

local inspectFrame = CreateFrame("Frame")
inspectFrame:RegisterEvent("INSPECT_READY")
inspectFrame:SetScript("OnEvent", function(_, _, guid)
    if not guid or isSecret(guid) then return end
    local prefix = IsInRaid() and "raid" or "party"
    for i = 1, GetNumGroupMembers() or 0 do
        local unit = prefix .. i
        local g = UnitGUID(unit)
        if g and not isSecret(g) and g == guid then storeUnit(unit); break end
    end
    -- Inspects started by the player or another addon also land here: we keep
    -- their data, but only our own request moves the queue on.
    if guid == ilvlPending then
        ilvlPending = nil
        if not (InspectFrame and InspectFrame:IsShown()) then ClearInspectPlayer() end
        C_Timer.After(1.5, processNextInspect)
    end
end)

function DPSSource:RefreshIlvl()
    wipe(ilvlQueue)
    storeUnit("player")
    local prefix = IsInRaid() and "raid" or "party"
    for i = 1, GetNumGroupMembers() or 0 do
        local unit = prefix .. i
        if UnitExists(unit) and not UnitIsUnit(unit, "player") then
            ilvlQueue[#ilvlQueue + 1] = unit
        end
    end
    processNextInspect()
end

function LISTERS.ILVL()
    local out = {}
    for name, e in pairs(ilvlCache) do
        if e.ilvl and GetTime() - e.time < ILVL_CACHE_TTL then
            out[#out + 1] = { name = name, class = e.class, dps = e.ilvl, hps = e.ilvl }
        end
    end
    return out
end

-- "MELEE" / "RANGED" when the player's spec was inspected, nil otherwise.
function DPSSource:GetCachedRange(name)
    local e = name and ilvlCache[fullName(name)]
    return e and e.range or nil
end

-- ============================================================
-- LOOKUP
-- Lists are rebuilt at most once per second: one split asks for every raid
-- member several times.
-- ============================================================
local CACHE_TTL = 1
local cache = {}                 -- source -> { time, list, full, short }

function DPSSource:Invalidate() wipe(cache) end

local function getCache(source)
    local c = cache[source]
    if c and GetTime() - c.time < CACHE_TTL then return c end
    local lister = LISTERS[source]
    local ok, list = true, {}
    if lister then ok, list = pcall(lister) end
    if not ok then
        DPSSource._lastError = list
        list = {}
    end
    c = { time = GetTime(), list = list, full = {}, short = {} }
    for _, rec in ipairs(list) do
        c.full[fullName(rec.name)] = rec
        local s = shortName(rec.name)
        -- false = two players share this short name: never guess between them.
        if c.short[s] == nil then c.short[s] = rec else c.short[s] = false end
    end
    cache[source] = c
    return c
end

-- ============================================================
-- PUBLIC API
-- ============================================================
function DPSSource:IsAvailable(source)
    if source == "DETAILS" then return (_G.Details or _G._detalhes) ~= nil end
    if source == "RECOUNT" then return _G.Recount ~= nil end
    if source == "SKADA"   then return _G.Skada ~= nil end
    if source == "BLIZZARD" then
        if not (C_DamageMeter and C_DamageMeter.GetCombatSessionFromType
                and Enum and Enum.DamageMeterType and Enum.DamageMeterSessionType) then
            return false
        end
        if not C_DamageMeter.IsDamageMeterAvailable then return true end
        local ok, available = pcall(C_DamageMeter.IsDamageMeterAvailable)
        return ok and not isSecret(available) and available and true or false
    end
    return true                  -- AUTO, ILVL, MANUAL
end

-- The source really used: the user's choice when it can work here, otherwise
-- the first loaded meter that has data, then the first loaded one.
function DPSSource:Resolve()
    local chosen = SplitW:GetDB().dpsSource or "AUTO"
    if chosen ~= "AUTO" and (chosen == "MANUAL" or LISTERS[chosen]) and self:IsAvailable(chosen) then
        return chosen
    end
    local first
    for _, source in ipairs(AUTO_ORDER) do
        if self:IsAvailable(source) then
            if #getCache(source).list > 0 then return source end
            first = first or source
        end
    end
    return first or "MANUAL"
end

function DPSSource:ListActors()
    return getCache(self:Resolve()).list
end

local function lookup(name, key)
    if not name then return nil end
    local c = getCache(DPSSource:Resolve())
    local rec = c.full[fullName(name)] or c.short[shortName(name)]
    return rec and rec[key] or nil
end

function DPSSource:GetDPS(name) return lookup(name, "dps") end
function DPSSource:GetHPS(name) return lookup(name, "hps") end

local SOURCE_LABELS = {
    DETAILS = "Details!", RECOUNT = "Recount", SKADA = "Skada",
}

function DPSSource:SourceLabel(source)
    if source == "BLIZZARD" then return L["Blizzard damage meter"] end
    if source == "ILVL"     then return L["Item Level (inspect)"] end
    if source == "AUTO"     then return L["Automatic (best available)"] end
    if source == "MANUAL"   then return L["Manual (per-player slider)"] end
    return SOURCE_LABELS[source] or tostring(source)
end

function DPSSource:ActiveSourceLabel()
    local chosen, used = SplitW:GetDB().dpsSource, self:Resolve()
    local text = self:SourceLabel(used)
    if used ~= "MANUAL" then
        text = text .. " — " .. string.format(L["%d players with data"], #getCache(used).list)
    end
    if used == "BLIZZARD" and self._blizzardLocked then
        text = text .. " " .. L["(locked during combat)"]
    end
    if chosen ~= used and chosen ~= "AUTO" then
        text = text .. " " .. string.format(L["(%s is not loaded)"], self:SourceLabel(chosen))
    end
    return text
end
