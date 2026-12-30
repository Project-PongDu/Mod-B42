-- KnoxScorpiaServer: 스콜피아 동작 시작 알림을 다른 클라에 전하고 반격과 스팅 피해를 넣는다 (MP 서버, SP). 규칙·수치는 shared/KnoxScorpia.lua 머리 주석.
--   클라가 보내는 것 : Start { zid, clip, dx, dy }  스트라이드(소유 클라)·버티기(소유 클라 또는 밀친 사람)·반격(밀친 사람)을 시작했다
--                      Stab  { zid }                 반격에 맞았다 (맞은 본인)
--                      Sting*                        스팅 단계 알림 (내용은 shared/KnoxScorpia.lua 의 C.sendSting 주석)
--   클라에 보내는 것 : Play  { zid, clip, dx, dy }  모든 클라. 이미 재생 중인 클라는 무시한다
--                      StingWarn, StingPierce, StingDrag, StingFree, StingDrop  모든 클라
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
local STING_MS  = 8000   -- 피어스 시작부터 맞았다는 알림을 받아 주는 시간
local STING_LAG = 4      -- 맞은 사람의 서버 좌표가 겨눈 자리에서 이만큼 벗어나도 받아 준다 (칸). 서버 좌표는 마지막 패킷 값이라 뒤처진다
local _sting = {}        -- [zid] = { t, x, y, who, pid, fin }  쏘고 있는 스팅 (MP)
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
    if not zid or not C.CLIP_MS[clip] or C.isSting(clip) or not dx or not dy then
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

-- ── 피해 ────────────────────────────────────────────────────────────────────
-- 전체 체력은 ReduceGeneralHealth 로 깎는다 (한 부위 AddDamage 는 부위 가중치 때문에 적힌 값보다 적게 깎인다. KnoxSlammerServer.lua 참고)
-- what = 로그에 쓸 이름, health = 깎을 체력, deepPct = 깊은 상처 확률(%), parts = 상처가 날 수 있는 부위
local function hurt(p, what, health, deepPct, parts)
    local who = tostring(p:getUsername())
    if p:isGodMod() or p:isInvincible() then
        print(LOG .. what .. " hurt skipped (god) player=" .. who)
        return
    end
    local bd = p:getBodyDamage()
    local before = bd:getOverallBodyHealth()
    local name = parts[ZombRand(#parts) + 1]
    local part = bd:getBodyPart(BodyPartType[name])
    local roll = ZombRand(100)
    local deep = roll < deepPct
    if deep then
        part:generateDeepWound()
    else
        part:setCut(true, true)   -- 둘째 true = 좀비 감염 없음
    end
    bd:ReduceGeneralHealth(health)
    for i = 0, BodyPartType.ToIndex(BodyPartType.MAX) - 1 do
        KnoxBody.syncPart(bd:getBodyPart(BodyPartType.FromIndex(i)))
    end
    bd:calculateOverallHealth()
    print(LOG .. what .. " hurt player=" .. who .. " injury=" .. (deep and "deep:" or "cut:") .. name .. " roll=" .. roll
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
    hurt(player, "counter", C.COUNTER_HEALTH, C.COUNTER_DEEP, C.COUNTER_PARTS)
end

-- ── 스팅 ────────────────────────────────────────────────────────────────────
local function hurtSting(player)
    hurt(player, "sting", C.STING_HEALTH, C.STING_DEEP, C.STING_PARTS)
end

local function hurtSlash(player)
    hurt(player, "slash", C.SLASH_HEALTH, C.SLASH_DEEP, C.SLASH_PARTS)
end

-- 보낸 사람 가까이에 있는 살아 있는 스콜피아인지. 아니면 nil, 이유
local function scorpiaNear(player, zid)
    local z = zid and findZombie(zid)
    if not C.isScorpia(z) or z:isDead() then return nil, "not a live scorpia" end
    local dx, dy = z:getX() - player:getX(), z:getY() - player:getY()
    if dx * dx + dy * dy > MAX_DIST * MAX_DIST then return nil, "too far" end
    return z, nil
end

local STING = {}

function STING.StingWarn(player, zid, a)
    local z, why = scorpiaNear(player, zid)
    if not z then return why end
    sendServerCommand(C.NET, "StingWarn", { zid = zid })
    return nil
end

function STING.StingPierce(player, zid, a)
    local z, why = scorpiaNear(player, zid)
    if not z then return why end
    local dx, dy, d = tonumber(a.dx), tonumber(a.dy), tonumber(a.d)
    if not dx or not dy or not d or d < 0 or d > C.STING_MAX + 0.01 then return "bad args" end
    _sting[zid] = { t = KnoxClock.now(), x = z:getX() + dx * d, y = z:getY() + dy * d }
    sendServerCommand(C.NET, "StingPierce", { zid = zid, dx = dx, dy = dy, d = d })
    return nil, string.format("aim=%.1f,%.1f d=%.1f", _sting[zid].x, _sting[zid].y, d)
end

function STING.StingHit(player, zid, a)
    local s = zid and _sting[zid]
    if not s then return "no sting" end
    if s.who then return "already caught " .. s.who end
    if KnoxClock.now() - s.t > STING_MS then return "too late" end
    if player:isDead() then return "dead" end
    local ox, oy = player:getX() - s.x, player:getY() - s.y
    if ox * ox + oy * oy > STING_LAG * STING_LAG then return string.format("server position %.1f tiles off", math.sqrt(ox * ox + oy * oy)) end
    local x, y, dx, dy, d, cap = tonumber(a.x), tonumber(a.y), tonumber(a.dx), tonumber(a.dy), tonumber(a.d), tonumber(a.cap)
    if not x or not y or not dx or not dy or not d or not cap or cap < 0 or cap > C.STING_DRAG then return "bad args" end
    s.who, s.pid = tostring(player:getUsername()), player:getOnlineID()
    s.fin = a.fin == true and d <= C.STING_MELEE
    hurtSting(player)
    sendServerCommand(C.NET, "StingDrag", { zid = zid, pid = s.pid, x = x, y = y, dx = dx, dy = dy, d = d, cap = cap, fin = s.fin })
    return nil, string.format("d=%.1f cap=%.1f fin=%s", d, cap, tostring(s.fin))
end

function STING.StingSlash(player, zid, a)
    local s = zid and _sting[zid]
    if not s or s.pid ~= player:getOnlineID() then return "not caught" end
    if not s.fin then return "no finisher for this sting" end
    if KnoxClock.now() - s.t > STING_MS then return "too late" end
    _sting[zid] = nil
    if player:isDead() then return "dead" end
    hurtSlash(player)
    return nil
end

function STING.StingFree(player, zid, a)
    local s = zid and _sting[zid]
    if not s or s.pid ~= player:getOnlineID() then return "not caught" end
    _sting[zid] = nil
    sendServerCommand(C.NET, "StingFree", { zid = zid, pid = s.pid, ms = tonumber(a.ms) or 0, why = tostring(a.why) })
    return nil, "ms=" .. tostring(a.ms) .. " why=" .. tostring(a.why)
end

function STING.StingDrop(player, zid, a)
    if not zid then return "bad args" end
    _sting[zid] = nil
    sendServerCommand(C.NET, "StingDrop", { zid = zid, why = tostring(a.why) })
    return nil, "why=" .. tostring(a.why)
end

-- SP 는 이 함수를 직접 부른다: 할 일은 피해뿐이다
function C.onSting(player, step, args)
    if not isServer() then
        if player:isDead() then return end
        if step == "StingHit" then hurtSting(player) elseif step == "StingSlash" then hurtSlash(player) end
        return
    end
    local fn = STING[step]
    if not fn then return end
    local zid = tonumber(args["zid"])
    local why, note = fn(player, zid, args)
    print(LOG .. step .. (why and " rejected: " .. why or "") .. " zid=" .. tostring(zid) .. " by=" .. tostring(player:getUsername()) .. " " .. (note or ""))
end

Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= C.NET or not player or not args then return end
    if command == "Start" then
        onStart(player, args)
    elseif command == "Stab" then
        C.onStab(player, tonumber(args["zid"]), nil)
    else
        C.onSting(player, command, args)
    end
end)

Events.OnZombieDead.Add(function(z)
    _last[z:getOnlineID()] = nil
    _sting[z:getOnlineID()] = nil
end)
