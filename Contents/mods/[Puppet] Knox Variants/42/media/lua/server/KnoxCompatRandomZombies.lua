-- Compatibility with zombie-stat randomizer mods. They re-roll speed/health/cognition for every zombie on a
-- timer (via makeInactive -> DoZombieStats), which turns a variant back into a regular zombie a few seconds
-- after it spawns. Both patches below make those mods skip zombies that wear a variant outfit.
-- No-op when the other mod is absent. lua/server is loaded on MP clients too, and those mods run their loops
-- on both sides, so this one file covers both.
require "KnoxVariantId"

KnoxCompat = KnoxCompat or {}

local LOG = "[KnoxVariants][Compat] "

local function isVariant(zombie)
    return zombie ~= nil and KnoxVariantId.kindOf(zombie) ~= nil
end

-- ── Random Zombies - Day and Night ──────────────────────────────────────────
-- Its per-zombie update is a field of the rzf_zombiesManager module table, so it can be wrapped.
function KnoxCompat.patchRandomZombies()
    if KnoxCompat.rzPatched then return end
    local ok, rzf = pcall(require, "rzf_zombiesManager")
    if not ok or type(rzf) ~= "table" or type(rzf.updateZombie) ~= "function" then
        print(LOG .. "RandomZombies not present - no patch needed")
        return
    end
    local original = rzf.updateZombie
    rzf.updateZombie = function(zombie, distribution, speedType, cognition)
        if isVariant(zombie) then
            return true   -- same value the original returns for a skipped zombie
        end
        return original(zombie, distribution, speedType, cognition)
    end
    KnoxCompat.rzPatched = true
    print(LOG .. "RandomZombies detected - updateZombie wrapped")
end

-- ── BLTRandomZombies ────────────────────────────────────────────────────────
-- Its update functions are file-local, so there is nothing to wrap per zombie. It does keep a skip cache in
-- zombie modData (BLTgen = pass number, BLTx/y/z = last square): a zombie already stamped with the current
-- pass number and still within 20 tiles is skipped. Stamp variants ahead of each pass.
-- The pass number is local too, but every visited zombie carries it, so at pass start the highest BLTgen in
-- the cell is the current one. makeDistribution is called exactly once at the start of each pass.
KnoxCompat.bltGen = nil

function KnoxCompat.bltStamp(zombie)
    local gen = KnoxCompat.bltGen
    if not gen or not zombie then return end
    local sq = zombie:getCurrentSquare()
    if not sq then return end
    local md = zombie:getModData()
    -- never lower a stamp: that would poison the next pass-number reading
    local cur = md.BLTgen
    if cur == nil or gen > cur then md.BLTgen = gen end
    md.BLTx = sq:getX()
    md.BLTy = sq:getY()
    md.BLTz = sq:getZ()
end

local function bltOnPassStart()
    local cell = getCell()
    local zeds = cell and cell:getZombieList()
    if not zeds then return end
    local gen = nil
    local n = zeds:size()
    for i = 0, n - 1 do
        local g = zeds:get(i):getModData().BLTgen
        if g and (not gen or g > gen) then gen = g end
    end
    if not gen then return end
    KnoxCompat.bltGen = gen
    local marked = 0
    for i = 0, n - 1 do
        local z = zeds:get(i)
        if isVariant(z) then
            KnoxCompat.bltStamp(z)
            marked = marked + 1
        end
    end
    if marked > 0 and not KnoxCompat.bltLogged then
        KnoxCompat.bltLogged = true
        print(LOG .. "BLTRandomZombies skip-cache stamping active (gen=" .. tostring(gen)
            .. ", marked=" .. tostring(marked) .. ")")
    end
end

function KnoxCompat.patchBLTRandomZombies()
    if KnoxCompat.bltPatched then return end
    if type(BLTRandomZombies) ~= "table" or type(BLTRandomZombies.makeDistribution) ~= "function" then
        print(LOG .. "BLTRandomZombies not present - no patch needed")
        return
    end
    local original = BLTRandomZombies.makeDistribution
    BLTRandomZombies.makeDistribution = function(...)
        local ok, err = pcall(bltOnPassStart)
        if not ok then print(LOG .. "BLT stamp error: " .. tostring(err)) end
        return original(...)
    end
    KnoxCompat.bltPatched = true
    print(LOG .. "BLTRandomZombies detected - makeDistribution wrapped")
end

-- Patch after every file is loaded: the other mod may define its functions after this file runs.
Events.OnGameStart.Add(KnoxCompat.patchRandomZombies)
Events.OnServerStarted.Add(KnoxCompat.patchRandomZombies)
Events.OnGameStart.Add(KnoxCompat.patchBLTRandomZombies)
