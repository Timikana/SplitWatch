local addonName, SplitW = ...

SplitW.Splitter = SplitW.Splitter or {}
local Splitter = SplitW.Splitter

-- Scores are computed once per split by SplitW:AssignScores: reading the meter
-- inside a sort comparator could return different values between two calls.
local function resolveDmgWeight(entry)  return entry.dmgScore  or 50 end
local function resolveHealWeight(entry) return entry.healScore or 50 end

-- ============================================================
-- CONSTRAINT DEFINITIONS — keyed into SplitW:GetDB().constraint*.
-- Each rule provides a class set; the resolver pass swaps minimally to
-- guarantee both teams have at least one matching class. Melee/ranged
-- is handled separately because it's a ratio, not a presence check.
-- ============================================================
Splitter.CONSTRAINTS = {
    -- Battle Rez in retail: Druid (Rebirth), DK (Raise Ally), Warlock (Soulstone).
    -- Hunter / Paladin / DH do NOT have an in-combat resurrection.
    { dbKey = "constraintBR",       id = "BR",
      classes = { DRUID = true, DEATHKNIGHT = true, WARLOCK = true } },
    -- Lust givers: Shaman (Heroism/BL), Mage (Time Warp), Hunter (Primal Rage,
    -- BM-only), Evoker (Fury of the Aspects). Hunter included as approximate;
    -- toggle off if your hunters are MM/Survival. WoW Forever has no raid-wide
    -- Bloodlust: the shaman version is a personal cooldown there.
    { dbKey = "constraintLust",     id = "LUST", notOnForever = true,
      classes = { SHAMAN = true, MAGE = true, HUNTER = true, EVOKER = true } },
    -- Mass Dispel: Priest (any spec).
    { dbKey = "constraintMassDisp", id = "MASS_DISPEL",
      classes = { PRIEST = true } },
    -- Decurse (Curse removal): Mage (Remove Curse), Druid (Remove Corruption),
    -- Shaman (Cleanse Spirit). Monk Detox handles Magic + Disease, NOT Curse.
    -- Paladin Cleanse Toxins handles Poison + Disease, NOT Curse.
    -- On WoW Forever shamans only cure poison and disease.
    { dbKey = "constraintDecurse",  id = "DECURSE",
      classes = { MAGE = true, DRUID = true, SHAMAN = not SplitW.IS_FOREVER or nil } },
    -- External tank CDs: Paladin (BoP / BoSac / LoH), Priest (Pain Sup / GS),
    -- Druid (Ironbark), Monk (Life Cocoon). All require a healer spec; we
    -- filter by entry.role = "HEALER" so a Ret Pala / Shadow Priest / Boomkin
    -- / WW Monk doesn't falsely satisfy the constraint.
    { dbKey = "constraintExternal", id = "EXTERNAL",
      classes = { PALADIN = true, PRIEST = true, DRUID = true, MONK = true },
      requireRole = "HEALER" },
    -- Soak immunities (full damage immunity for ~5-8s): Paladin (Divine Shield),
    -- Mage (Ice Block), Hunter (Aspect of the Turtle). Useful for soak-mechanic
    -- fights where one player has to eat a hit and survive via immunity.
    { dbKey = "constraintSoak",     id = "SOAK",
      classes = { PALADIN = true, MAGE = true, HUNTER = true } },
}

function Splitter:IsConstraintAvailable(dbKey)
    for _, c in ipairs(self.CONSTRAINTS) do
        if c.dbKey == dbKey then return not (c.notOnForever and SplitW.IS_FOREVER) end
    end
    return true
end

-- Class → default attack range (approximate; the most common DPS spec).
-- An entry can override this by setting entry.attackRange directly (e.g.
-- via inspect spec when the DPSSource ilvl scan also captures spec).
Splitter.CLASS_RANGE = {
    ROGUE       = "MELEE",   WARRIOR     = "MELEE",
    DEATHKNIGHT = "MELEE",   DEMONHUNTER = "MELEE",
    MONK        = "MELEE",   PALADIN     = "MELEE",
    MAGE        = "RANGED",  WARLOCK     = "RANGED",
    EVOKER      = "RANGED",  PRIEST      = "RANGED",
    HUNTER      = "RANGED",
    DRUID       = "RANGED",  -- Balance more common as DPS
    SHAMAN      = "RANGED",  -- Elemental more common as DPS
}

local function entryRange(entry)
    return entry.attackRange or Splitter.CLASS_RANGE[entry.class] or "MELEE"
end

local function teamHasClass(team, classSet, requireRole)
    for _, e in ipairs(team) do
        if classSet[e.class] and (not requireRole or e.role == requireRole) then
            return true
        end
    end
    return false
end

-- ============================================================
-- COMPUTE
-- roster: { tanks={}, healers={}, dps={}, raid=N }
-- Returns: { teamA = {entries}, teamB = {entries},
--           scoreA, scoreB        (DPS damage score per team)
--           healScoreA, healScoreB (HPS healing score per team)
--           tanksA, tanksB, healsA, healsB, dpsA, dpsB,
--           warnings = { "..." } }
-- ============================================================
function Splitter:Compute(roster)
    local A, B = {}, {}
    local tanksA, tanksB = 0, 0
    local healsA, healsB = 0, 0
    local dpsA, dpsB = 0, 0
    local sumA, sumB = 0, 0          -- damage scores
    local healSumA, healSumB = 0, 0  -- healing scores
    local warnings = {}

    -- Tag locked entries from the saved manual locks. Locked players get
    -- placed on their pinned team first and are skipped by all later passes.
    local locks = SplitW:GetDB().lockedTeams or {}
    local function applyLockTag(list)
        for _, e in ipairs(list) do
            e.locked = locks[e.name] -- "A" / "B" / nil
        end
    end
    applyLockTag(roster.tanks)
    applyLockTag(roster.healers)
    applyLockTag(roster.dps)

    local noData = SplitW:AssignScores(roster)
    if noData then table.insert(warnings, "NO_DATA") end
    if (roster.noRole or 0) > 0 then table.insert(warnings, "NO_ROLE") end

    -- Tanks: respect lock first, otherwise place on whichever team has
    -- FEWER tanks so far (tie → A). This guarantees an even split when
    -- there are 2+ tanks even if some are pre-locked: with one tank
    -- locked to A, the second unlocked tank goes to B automatically.
    for _, t in ipairs(roster.tanks) do
        local target = t.locked or (tanksA <= tanksB and "A" or "B")
        t.team = target
        if target == "A" then
            table.insert(A, t); tanksA = tanksA + 1
        else
            table.insert(B, t); tanksB = tanksB + 1
        end
    end
    if #roster.tanks == 1 then
        table.insert(warnings, "ONE_TANK")
    elseif #roster.tanks == 0 then
        table.insert(warnings, "NO_TANK")
    end

    -- Healers: place locked first to seed the score totals, then snake the rest
    -- by HPS desc.
    table.sort(roster.healers, function(x, y)
        return resolveHealWeight(x) > resolveHealWeight(y)
    end)
    for _, h in ipairs(roster.healers) do
        if h.locked then
            local w = resolveHealWeight(h)
            h.team = h.locked
            if h.locked == "A" then
                table.insert(A, h); healsA = healsA + 1; healSumA = healSumA + w
            else
                table.insert(B, h); healsB = healsB + 1; healSumB = healSumB + w
            end
        end
    end
    for _, h in ipairs(roster.healers) do
        if not h.locked then
            local w = resolveHealWeight(h)
            if healSumA <= healSumB then
                h.team = "A"
                table.insert(A, h); healsA = healsA + 1; healSumA = healSumA + w
            else
                h.team = "B"
                table.insert(B, h); healsB = healsB + 1; healSumB = healSumB + w
            end
        end
    end

    -- DPS: locked first (seed scores), then snake the rest by DPS desc.
    table.sort(roster.dps, function(x, y)
        return resolveDmgWeight(x) > resolveDmgWeight(y)
    end)
    for _, d in ipairs(roster.dps) do
        if d.locked then
            local w = resolveDmgWeight(d)
            d.team = d.locked
            if d.locked == "A" then
                table.insert(A, d); dpsA = dpsA + 1; sumA = sumA + w
            else
                table.insert(B, d); dpsB = dpsB + 1; sumB = sumB + w
            end
        end
    end
    for _, d in ipairs(roster.dps) do
        if not d.locked then
            local w = resolveDmgWeight(d)
            if sumA <= sumB then
                d.team = "A"
                table.insert(A, d); dpsA = dpsA + 1; sumA = sumA + w
            else
                d.team = "B"
                table.insert(B, d); dpsB = dpsB + 1; sumB = sumB + w
            end
        end
    end

    -- Size rebalance pass — the per-role snake distribution can produce
    -- uneven team sizes when role counts are odd (e.g. 2T + 1H + 17DPS = 20
    -- → 1T+1H+9DPS = 11 vs 1T+0H+8DPS = 9, a gap of 2). For an even raid we
    -- want a 0-gap split, for an odd raid we tolerate a 1-gap. Move the
    -- weakest DPS from the larger team to the smaller one until the gap is
    -- ≤ 1. Picking the weakest minimises the score-balance disruption.
    local function _moveWeakestDps(fromTeam, fromIsA)
        for i = #fromTeam, 1, -1 do
            local e = fromTeam[i]
            if e.role ~= "TANK" and e.role ~= "HEALER" and not e.locked then
                table.remove(fromTeam, i)
                local w = resolveDmgWeight(e)
                if fromIsA then
                    table.insert(B, e); e.team = "B"
                    sumA = sumA - w; sumB = sumB + w
                    dpsA = dpsA - 1; dpsB = dpsB + 1
                else
                    table.insert(A, e); e.team = "A"
                    sumB = sumB - w; sumA = sumA + w
                    dpsB = dpsB - 1; dpsA = dpsA + 1
                end
                return true
            end
        end
        return false
    end
    while math.abs(#A - #B) > 1 do
        if not _moveWeakestDps(#A > #B and A or B, #A > #B) then break end
    end

    -- Constraint resolver pass. Each toggled constraint either runs a
    -- presence check (class set in CONSTRAINTS) or the melee/ranged ratio.
    -- Swap candidates with similar DPS scores so the balance doesn't tank.
    local db = SplitW:GetDB()

    -- Constraints already met. A later swap must not undo them.
    local satisfied = {}
    local function swapKeeps(teamX, i, teamY, j, extra)
        teamX[i], teamY[j] = teamY[j], teamX[i]
        local ok = true
        local function holds(c)
            return teamHasClass(A, c.classes, c.requireRole) and teamHasClass(B, c.classes, c.requireRole)
        end
        for _, c in ipairs(satisfied) do
            if not holds(c) then ok = false; break end
        end
        if ok and extra and not holds(extra) then ok = false end
        teamX[i], teamY[j] = teamY[j], teamX[i]
        return ok
    end

    -- Swap a DPS entry of (sourceTeam, lookingForClasses) with a DPS entry
    -- in (lackingTeam) that does NOT match the classes. Pick the swap that
    -- minimises |scoreA - scoreB| change.
    local function ensurePresence(constraint)
        local hasA = teamHasClass(A, constraint.classes, constraint.requireRole)
        local hasB = teamHasClass(B, constraint.classes, constraint.requireRole)
        if hasA and hasB then
            satisfied[#satisfied + 1] = constraint
            return true
        end
        if not hasA and not hasB then
            table.insert(warnings, "CONSTRAINT_MISSING_" .. constraint.id)
            return false
        end
        local lacking      = hasA and B or A
        local lackingIsA   = not hasA
        local source       = hasA and A or B
        -- For role-filtered constraints (e.g. EXTERNAL needs a HEALER), the
        -- swap must move a player of THAT role between teams. Default to DPS
        -- swaps for pure-class constraints.
        local swapRole     = constraint.requireRole or "DAMAGER"
        -- A healer swap changes the healing balance, a DPS swap the damage one.
        local healerSwap   = swapRole == "HEALER"
        local weightOf     = healerSwap and resolveHealWeight or resolveDmgWeight
        local gap          = healerSwap and (healSumA - healSumB) or (sumA - sumB)
        local bestI, bestJ, bestDelta
        for i, candidate in ipairs(source) do
            if candidate.role == swapRole and constraint.classes[candidate.class]
               and not candidate.locked then
                for j, target in ipairs(lacking) do
                    if target.role == swapRole
                       and not constraint.classes[target.class]
                       and not target.locked then
                        -- `lacking` gains the candidate and loses the target,
                        -- the other team the opposite: the gap moves by twice that.
                        local diff = 2 * (weightOf(candidate) - weightOf(target))
                        local delta = math.abs(gap + (lackingIsA and diff or -diff))
                        if (not bestDelta or delta < bestDelta)
                           and swapKeeps(source, i, lacking, j, constraint) then
                            bestDelta, bestI, bestJ = delta, i, j
                        end
                    end
                end
            end
        end
        if not bestI then
            table.insert(warnings, "CONSTRAINT_UNSWAPPABLE_" .. constraint.id)
            return false
        end
        local cand, targ = source[bestI], lacking[bestJ]
        source[bestI], lacking[bestJ] = targ, cand
        cand.team, targ.team = (lackingIsA and "A" or "B"), (lackingIsA and "B" or "A")
        local diff = weightOf(cand) - weightOf(targ)
        if not lackingIsA then diff = -diff end
        if healerSwap then
            healSumA, healSumB = healSumA + diff, healSumB - diff
        else
            sumA, sumB = sumA + diff, sumB - diff
        end
        satisfied[#satisfied + 1] = constraint
        return true
    end

    for _, c in ipairs(Splitter.CONSTRAINTS) do
        if db[c.dbKey] and self:IsConstraintAvailable(c.dbKey) then ensurePresence(c) end
    end

    -- Melee/ranged equalisation — count DPS-only, then swap until |diff| ≤ 1.
    local function countMelee(team)
        local m = 0
        for _, e in ipairs(team) do
            if e.role == "DAMAGER" and entryRange(e) == "MELEE" then m = m + 1 end
        end
        return m
    end
    if db.constraintMR then
        local guard = 0
        while guard < 20 do
            guard = guard + 1
            local mA, mB = countMelee(A), countMelee(B)
            if math.abs(mA - mB) <= 1 then break end
            local fromTeam, fromIsA = (mA > mB) and A or B, mA > mB
            local toTeam = fromIsA and B or A
            -- Find a melee in source + a ranged in target with similar score.
            local bestI, bestJ, bestDelta
            for i, src in ipairs(fromTeam) do
                if src.role == "DAMAGER" and entryRange(src) == "MELEE" and not src.locked then
                    for j, tgt in ipairs(toTeam) do
                        if tgt.role == "DAMAGER" and entryRange(tgt) == "RANGED" and not tgt.locked then
                            local ws, wt = resolveDmgWeight(src), resolveDmgWeight(tgt)
                            local delta = math.abs((sumA - sumB)
                                + 2 * (fromIsA and (wt - ws) or (ws - wt)))
                            if (not bestDelta or delta < bestDelta)
                               and swapKeeps(fromTeam, i, toTeam, j) then
                                bestDelta, bestI, bestJ = delta, i, j
                            end
                        end
                    end
                end
            end
            if not bestI then
                table.insert(warnings, "CONSTRAINT_UNSWAPPABLE_MR")
                break
            end
            local s, t = fromTeam[bestI], toTeam[bestJ]
            fromTeam[bestI], toTeam[bestJ] = t, s
            s.team, t.team = fromIsA and "B" or "A", fromIsA and "A" or "B"
            local ws, wt = resolveDmgWeight(s), resolveDmgWeight(t)
            if fromIsA then
                sumA = sumA + (wt - ws); sumB = sumB + (ws - wt)
            else
                sumB = sumB + (wt - ws); sumA = sumA + (ws - wt)
            end
        end
    end

    -- Slot warnings: a raid has 8 subgroups of 5. Worst case each team gets up
    -- to 4 subgroups = 20 players. Anything beyond 40 total is impossible anyway.
    if #A > 20 then table.insert(warnings, "TEAM_A_OVER") end
    if #B > 20 then table.insert(warnings, "TEAM_B_OVER") end

    -- Uneven warning (informational): when team sizes differ by more than 1,
    -- the score balance is already optimized but the player-count gap is real.
    if math.abs(#A - #B) > 1 then
        table.insert(warnings, "UNEVEN_TEAMS")
    end

    return {
        teamA   = A, teamB   = B,
        scoreA  = sumA, scoreB = sumB,
        healScoreA = healSumA, healScoreB = healSumB,
        tanksA  = tanksA, tanksB = tanksB,
        healsA  = healsA, healsB = healsB,
        dpsA    = dpsA, dpsB = dpsB,
        warnings = warnings,
        noRole   = roster.noRole or 0,
        signature = SplitW.Roster:Signature(roster),
    }
end

-- ============================================================
-- TEAM → SUBGROUP MAPPING (dynamic, supports 10 to 40-man raids)
-- For team size N, each team uses ceil(N/5) subgroups (capped at 4 since
-- a WoW raid only has 8 subgroups total):
--   10-man  → A=group 1,           B=group 2              (5 max each)
--   11-20   → A=groups 1+2,        B=groups 3+4           (10 max each)
--   21-30   → A=groups 1+2+3,      B=groups 4+5+6         (15 max each)
--   31-40   → A=groups 1+2+3+4,    B=groups 5+6+7+8       (20 max each)
-- ============================================================
function Splitter:GetTargetGroups(split, teamSize)
    local maxTeam = teamSize or math.max(#split.teamA, #split.teamB)
    local perTeam = math.max(1, math.min(4, math.ceil(maxTeam / 5)))
    local A, B = {}, {}
    for i = 1, perTeam do A[#A + 1] = i end
    for i = 1, perTeam do B[#B + 1] = perTeam + i end
    return A, B
end

-- ============================================================
-- TARGET SUBGROUPS
-- positions: Roster:Positions(), every raid member with their live subgroup.
-- Returns name -> subgroup for ALL of them, never more than 5 per subgroup.
-- Members who are not in the split keep their place when there is room;
-- otherwise they go to the last free subgroup.
-- ============================================================
local GROUP_SIZE, NUM_GROUPS = 5, 8

function Splitter:BuildTargets(split, positions)
    local groupsA, groupsB = self:GetTargetGroups(split)
    local teamOf = {}
    for _, e in ipairs(split.teamA) do teamOf[e.name] = "A" end
    for _, e in ipairs(split.teamB) do teamOf[e.name] = "B" end

    local count, targets = {}, {}
    for g = 1, NUM_GROUPS do count[g] = 0 end
    local function place(p, g)
        targets[p.name] = g
        count[g] = count[g] + 1
    end
    local function firstFree(groups)
        for _, g in ipairs(groups) do
            if count[g] < GROUP_SIZE then return g end
        end
    end
    local lastFirst = {}
    for g = NUM_GROUPS, 1, -1 do lastFirst[#lastFirst + 1] = g end

    local function assign(team, groups)
        local allowed = {}
        for _, g in ipairs(groups) do allowed[g] = true end
        -- Players already in one of the right subgroups stay: fewer moves.
        for _, p in ipairs(positions) do
            if teamOf[p.name] == team and allowed[p.subgroup] and count[p.subgroup] < GROUP_SIZE then
                place(p, p.subgroup)
            end
        end
        for _, p in ipairs(positions) do
            if teamOf[p.name] == team and not targets[p.name] then
                place(p, firstFree(groups) or firstFree(lastFirst))
            end
        end
    end
    assign("A", groupsA)
    assign("B", groupsB)
    assign(nil, { 1, 2, 3, 4, 5, 6, 7, 8 })
    return targets
end

-- ============================================================
-- NEXT MOVE
-- Returns { name, raidIndex, target, swapIndex, swapName } or nil when nobody
-- is left to move. In order of preference:
--   1. a swap that puts both players in the right place
--   2. a plain move into a subgroup with room
--   3. a swap with someone who has to leave the full target subgroup
-- Each one puts at least one player in their final subgroup.
-- ============================================================
function Splitter:NextMove(targets, positions, skip)
    local count = {}
    for _, p in ipairs(positions) do count[p.subgroup] = (count[p.subgroup] or 0) + 1 end

    local move, swap
    for _, p in ipairs(positions) do
        local target = targets[p.name]
        if target and target ~= p.subgroup and not (skip and skip[p.name]) then
            local hasRoom = (count[target] or 0) < GROUP_SIZE
            if hasRoom and not move then
                move = { name = p.name, raidIndex = p.raidIndex, target = target }
            end
            for _, q in ipairs(positions) do
                if q.subgroup == target and targets[q.name] ~= target then
                    local s = { name = p.name, raidIndex = p.raidIndex, target = target,
                                swapIndex = q.raidIndex, swapName = q.name }
                    if targets[q.name] == p.subgroup then return s end
                    if not hasRoom and not swap then swap = s end
                end
            end
        end
    end
    return move or swap
end

-- Number of calls Apply will need, by playing the moves on a copy.
function Splitter:CountMoves(targets, positions)
    local sim, byName = {}, {}
    for i, p in ipairs(positions) do
        sim[i] = { name = p.name, raidIndex = p.raidIndex, subgroup = p.subgroup }
        byName[p.name] = sim[i]
    end
    local n = 0
    while n < 2 * #sim do
        local move = self:NextMove(targets, sim)
        if not move then break end
        n = n + 1
        local p = byName[move.name]
        if move.swapName then byName[move.swapName].subgroup = p.subgroup end
        p.subgroup = move.target
    end
    return n
end
