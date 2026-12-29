-- KnoxScorpiaServer: 스콜피아 동작 시작 알림을 다른 클라에 전하고 반격 피해를 넣는다 (MP 서버, SP). 규칙·수치는 shared/KnoxScorpia.lua 머리 주석.
--   클라가 보내는 것 : Start { zid, clip, dx, dy }  스트라이드(소유 클라)·버티기(소유 클라 또는 밀친 사람)·반격(밀친 사람)을 시작했다
--                      Stab  { zid }                 반격에 맞았다 (맞은 본인)
--   클라에 보내는 것 : Play  { zid, clip, dx, dy }  모든 클라. 이미 재생 중인 클라는 무시한다
-- 판단은 클라가 한다. 서버는 그 좀비가 스콜피아인지, 보낸 사람이 가까이 있는지, 정말 반격 중이었는지만 확인한다.
require "KnoxClock"
require "KnoxScorpia"
require "KnoxBody"
local C   = KnoxScorpia
local LOG = "[KnoxVariants][ScorpiaServer] "

if isClient() then return end

local MAX_DIST  = 100    -- 보낸 사람과 좀비 사이 (칸). 좀비가 클라에 로드되는 범위보다 넉넉하게
local REPEAT_MS = 700    -- 같은 좀비의 같은 동작 알림이 겹쳐 오면(소유 클라와 밀친 사람이 둘 다 보냄) 한 번만 전한다
local STAB_MS   = 4000   -- 반격 시작부터 맞았다는 알림을 받아 주는 시간. 다 뻗는 0.56초 + 왕복 지연
local _last = {}         -- [zid] = { clip, t }
local _counter = {}      -- [zid] = { t, hit = { [플레이어 이름] = true } }  최근 반격 (MP). 찌른 직후 죽어도 피해가 들어가게 사망 때 지우지 않는다

local function findZombie(zid)
    local cell = getCell()
    local list = cell and cell:getZombieList()
    if not list then return nil end
    for i = 0, list:size() - 1 do
        local z = list:get(i)
        if z and z:getOnlineID() == zid then return z end
    end
    return nil
end

local function openCounter(zid, t)
    local old = {}
    for id, c in pairs(_counter) do
        if t - c.t > STAB_MS then old[#old + 1] = id end
    end
    for _, id in ipairs(old) do _counter[id] = nil end
    _counter[zid] = { t = t, hit = {} }
end

local function onStart(player, args)
    local zid, clip = tonumber(args["zid"]), tostring(args["clip"])
    local dx, dy = tonumber(args["dx"]), tonumber(args["dy"])
    if not zid or not C.CLIP_MS[clip] or not dx or not dy then
        print(LOG .. "start rejected: bad args zid=" .. tostring(args["zid"]) .. " clip=" .. clip)
        return
    end
    local z = findZombie(zid)
    if not C.isScorpia(z) or z:isDead() then
        print(LOG .. "start rejected: not a live scorpia zid=" .. tostring(zid) .. " clip=" .. clip)
        return
    end
    local ddx, ddy = z:getX() - player:getX(), z:getY() - player:getY()
    if ddx * ddx + ddy * ddy > MAX_DIST * MAX_DIST then
        print(LOG .. "start rejected: too far zid=" .. tostring(zid) .. " by=" .. tostring(player:getUsername()))
        return
    end
    local t, last = KnoxClock.now(), _last[zid]
    if last and last.clip == clip and t - last.t < REPEAT_MS then return end
    _last[zid] = { clip = clip, t = t }
    if clip == "BraceCounter" then openCounter(zid, t) end
    sendServerCommand(C.NET, "Play", { zid = zid, clip = clip, dx = dx, dy = dy })
    print(LOG .. "play zid=" .. tostring(zid) .. " clip=" .. clip .. " by=" .. tostring(player:getUsername())
        .. string.format(" at=%.1f,%.1f dir=%.2f,%.2f", z:getX(), z:getY(), dx, dy))
end

-- ── 반격 피해 ───────────────────────────────────────────────────────────────
-- 전체 체력은 ReduceGeneralHealth 로 깎는다 (한 부위 AddDamage 는 부위 가중치 때문에 적힌 값보다 적게 깎인다. KnoxSlammerServer.lua 참고)
local function hurt(p)
    local who = tostring(p:getUsername())
    if p:isGodMod() or p:isInvincible() then
        print(LOG .. "counter hurt skipped (god) player=" .. who)
        return
    end
    local bd = p:getBodyDamage()
    local before = bd:getOverallBodyHealth()
    local name = C.COUNTER_PARTS[ZombRand(#C.COUNTER_PARTS) + 1]
    local part = bd:getBodyPart(BodyPartType[name])
    local roll = ZombRand(100)
    local deep = roll < C.COUNTER_DEEP
    if deep then
        part:generateDeepWound()
    else
        part:setCut(true, true)   -- 둘째 true = 좀비 감염 없음
    end
    bd:ReduceGeneralHealth(C.COUNTER_HEALTH)
    for i = 0, BodyPartType.ToIndex(BodyPartType.MAX) - 1 do
        KnoxBody.syncPart(bd:getBodyPart(BodyPartType.FromIndex(i)))
    end
    bd:calculateOverallHealth()
    print(LOG .. "counter hurt player=" .. who .. " injury=" .. (deep and "deep:" or "cut:") .. name .. " roll=" .. roll
        .. string.format(" health %.1f -> %.1f", before, bd:getOverallBodyHealth()))
end

-- z 는 SP 에서만 온다. MP 는 반격 한 번에 사람마다 한 번만 받는다
function C.onStab(player, zid, z)
    if player:isDead() then return end
    if not z then
        local who, c = tostring(player:getUsername()), zid and _counter[zid]
        local why = nil
        if not c then
            why = "no counter"
        elseif KnoxClock.now() - c.t > STAB_MS then
            why = "too late"
        elseif c.hit[who] then
            why = "already hit"
        end
        if why then
            print(LOG .. "stab rejected: " .. why .. " zid=" .. tostring(zid) .. " player=" .. who)
            return
        end
        c.hit[who] = true
    end
    hurt(player)
end

Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= C.NET or not player or not args then return end
    if command == "Start" then
        onStart(player, args)
    elseif command == "Stab" then
        C.onStab(player, tonumber(args["zid"]), nil)
    end
end)

Events.OnZombieDead.Add(function(z)
    _last[z:getOnlineID()] = nil
end)
