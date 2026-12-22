local addonName, SplitW = ...

SplitW.Apply = SplitW.Apply or {}
local Apply = SplitW.Apply
local L = SplitW.L

local STEP_DELAY    = 0.15   -- between two calls, and between two checks
local MOVE_TIMEOUT  = 1.5    -- how long the server gets to confirm a move
local MAX_ATTEMPTS  = 3      -- per player, before we leave them where they are
local MAX_MOVES     = 120    -- hard stop if other officers undo our moves

local PREFIX, PREFIX_ERR = "|cffffd100SplitWatch:|r ", "|cffff5555SplitWatch:|r "

-- ============================================================
-- PERMISSION GATE
-- ============================================================
local function hasRank()
    return UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")
end

function Apply:CanApply()
    if SplitW.Roster and SplitW.Roster:IsTestMode() then
        return false, L["test mode active — apply is disabled"]
    end
    if not IsInRaid() then
        return false, L["not in a raid"]
    end
    if not hasRank() then
        return false, L["leader or assistant required"]
    end
    return true
end

-- ============================================================
-- BROADCAST
-- ============================================================
local CHAT_LIMIT = 255       -- bytes per chat message

local function sendChat(text, channel)
    local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or _G.SendChatMessage
    if send then pcall(send, text, channel) end
end

local function broadcastTeam(label, team, channel)
    local head = "[SplitWatch] " .. label .. ": "
    local line = head
    for _, e in ipairs(team) do
        local name = e.name:match("^([^-]+)") or e.name
        local piece = (line == head) and name or (", " .. name)
        if #line + #piece > CHAT_LIMIT then
            sendChat(line, channel)
            line = head .. name
        else
            line = line .. piece
        end
    end
    if line ~= head then sendChat(line, channel) end
end

local function broadcastSplit(split)
    local db = SplitW:GetDB()
    if not db.broadcastOnApply then return end
    local channel = db.broadcastChannel or "RAID"
    if channel == "RAID_WARNING" and not hasRank() then channel = "RAID" end
    -- /say from an addon needs a key press outside instances.
    if channel == "SAY" and not IsInInstance() then channel = "RAID" end
    broadcastTeam("Team A", split.teamA, channel)
    broadcastTeam("Team B", split.teamB, channel)
end

-- ============================================================
-- RUN
-- One move at a time. Before each move we read the raid again, so joins,
-- leaves and manual moves made meanwhile are taken into account. A move only
-- counts once the roster shows it: SetRaidSubgroup reports nothing when it
-- fails, for example on a full group.
-- Both SetRaidSubgroup and SwapRaidSubgroup are combat-locked.
-- ============================================================
Apply._run = nil             -- the active run; timers of older runs see it changed

local function finish(run)
    Apply._run = nil
    local missing = {}
    for _, p in ipairs(SplitW.Roster:Positions()) do
        local target = run.targets[p.name]
        if target and target ~= p.subgroup then missing[#missing + 1] = p.name end
    end
    if #missing == 0 then
        local db = SplitW:GetDB()
        db.lastAppliedSplit = {}
        for _, e in ipairs(run.split.teamA) do db.lastAppliedSplit[e.name] = "A" end
        for _, e in ipairs(run.split.teamB) do db.lastAppliedSplit[e.name] = "B" end
        local text = L["split applied"]
        if db.showOnApply then
            text = text .. string.format(" A: %d (%dT %dH %dDPS) / B: %d (%dT %dH %dDPS)",
                #run.split.teamA, run.split.tanksA, run.split.healsA, run.split.dpsA,
                #run.split.teamB, run.split.tanksB, run.split.healsB, run.split.dpsB)
        end
        print(PREFIX .. text)
        broadcastSplit(run.split)
    else
        print(PREFIX_ERR .. string.format(L["split incomplete — %d players could not be moved: %s"],
            #missing, table.concat(missing, ", ")))
    end
    if SplitW.RefreshAll then SplitW:RefreshAll() end
end

local step

local function schedule(run, delay)
    C_Timer.After(delay, function()
        if Apply._run == run and not run.paused then step(run) end
    end)
end

-- Returns true while the last move is still waiting for the server.
local function pendingMove(run, positions)
    local move = run.pending
    if not move then return false end
    local current
    for _, p in ipairs(positions) do
        if p.name == move.name then current = p.subgroup; break end
    end
    if current == nil or current == move.target then
        run.pending = nil
        return false
    end
    if GetTime() < move.deadline then return true end
    run.attempts[move.name] = (run.attempts[move.name] or 0) + 1
    if run.attempts[move.name] >= MAX_ATTEMPTS then run.skip[move.name] = true end
    run.pending = nil
    return false
end

step = function(run)
    if InCombatLockdown() then
        run.paused = true
        print(PREFIX .. L["combat detected — resuming after combat ends"])
        return
    end
    if not (IsInRaid() and hasRank()) then
        Apply._run = nil
        print(PREFIX_ERR .. L["lost lead/assist — apply aborted"])
        return
    end
    local positions = SplitW.Roster:Positions()
    if pendingMove(run, positions) then
        schedule(run, STEP_DELAY)
        return
    end
    local move = SplitW.Splitter:NextMove(run.targets, positions, run.skip)
    if not move or run.moves >= MAX_MOVES then
        finish(run)
        return
    end
    run.moves = run.moves + 1
    move.deadline = GetTime() + MOVE_TIMEOUT
    run.pending = move
    if move.swapIndex then
        SwapRaidSubgroup(move.raidIndex, move.swapIndex)
    else
        SetRaidSubgroup(move.raidIndex, move.target)
    end
    schedule(run, STEP_DELAY)
end

-- Entry point for the UI: asks first when the user wants a confirmation.
function Apply:Request()
    local ok, err = self:CanApply()
    if not ok then
        print(PREFIX_ERR .. err)
        return
    end
    if SplitW:GetDB().confirmApply then
        StaticPopup_Show("SPLITWATCH_CONFIRM_APPLY")
    else
        self:Run()
    end
end

function Apply:Run()
    local ok, err = self:CanApply()
    if not ok then
        print(PREFIX_ERR .. err)
        return
    end
    local db = SplitW:GetDB()
    local split = db.lastSplit or SplitW:ComputeSplit()
    local positions = SplitW.Roster:Positions()

    local inSplit, known = {}, 0
    for _, team in ipairs({ split.teamA, split.teamB }) do
        for _, e in ipairs(team) do inSplit[e.name] = true end
    end
    for _, p in ipairs(positions) do
        if inSplit[p.name] then known = known + 1 end
    end
    if known == 0 then
        print(PREFIX_ERR .. L["this split does not match the current raid — recompute it first"])
        return
    end
    if known < #positions then
        print(PREFIX .. string.format(
            L["%d raid members are not in this split — recompute to include them"], #positions - known))
    end

    local targets = SplitW.Splitter:BuildTargets(split, positions)
    local count = SplitW.Splitter:CountMoves(targets, positions)
    if count == 0 then
        self:Cancel()
        print(PREFIX .. L["nothing to do — split already matches"])
        return
    end
    if db.showOnApply then
        print(PREFIX .. string.format(L["applying split — %d moves queued"], count))
    end
    local run = { split = split, targets = targets, moves = 0, attempts = {}, skip = {} }
    self._run = run
    step(run)
end

function Apply:OnCombatEnd()
    local run = self._run
    if not (run and run.paused) then return end
    run.paused = false
    if run.pending then run.pending.deadline = GetTime() + MOVE_TIMEOUT end
    print(PREFIX .. L["combat ended — resuming apply"])
    schedule(run, 0.3)
end

function Apply:Cancel()
    self._run = nil
end
