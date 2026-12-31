-- KnoxScorpiaServer: 스콜피아 동작 시작 알림을 다른 클라에 전하고 반격·스팅·중거리 공격 피해를 넣는다 (MP 서버, SP). 규칙·수치는 shared/KnoxScorpia.lua 머리 주석.
--   클라가 보내는 것 : Start { zid, clip, dx, dy }  스트라이드·중거리 공격(소유 클라)·버티기(소유 클라 또는 밀친 사람)·반격(밀친 사람)을 시작했다
--                      Stab  { zid }                 반격에 맞았다 (맞은 본인)
--                      Wall  { zid, dx, dy }         두드리기 대신 쓴 내려찍기가 닿았다 (소유 클라). 그쪽 맨 앞 장애물 하나를 부순다
--                      Sting*, Mid*                  스팅과 중거리 공격 알림 (내용은 shared/KnoxScorpia.lua 의 C.sendSting 주석)
--   클라에 보내는 것 : Play  { zid, clip, dx, dy }  모든 클라. 이미 재생 중인 클라는 무시한다
--                      StingWarn, StingPierce, StingAim, StingDrag, StingFree, StingDrop, MidAim, MidHit  모든 클라
-- 판단은 클라가 한다. 서버는 그 좀비가 스콜피아인지, 보낸 사람이 가까이 있는지, 정말 그 공격 중이었는지만 확인한다.
require "KnoxClock"
require "KnoxScorpia"
require "KnoxSlammer"
require "KnoxBody"
local C   = KnoxScorpia
local LOG = "[KnoxVariants][ScorpiaServer] "

if isClient() then return end

local MAX_DIST  = 100    -- 보낸 사람과 좀비 사이 (칸). 좀비가 클라에 로드되는 범위보다 넉넉하게
local REPEAT_MS = 700    -- 같은 좀비의 같은 동작 알림이 겹쳐 오면(소유 클라와 밀친 사람이 둘 다 보냄) 한 번만 전한다
local STAB_MS   = 4000   -- 반격 시작부터 맞았다는 알림을 받아 주는 시간. 다 뻗는 0.56초 + 왕복 지연
local STING_MS  = 8000   -- 피어스 시작부터 맞았다는 알림을 받아 주는 시간
local AIM_MS    = 2000   -- 피어스 시작부터 고정한 자리 알림을 받아 주는 시간. 고정하는 0.33초 + 지연
local MID_MS    = 4000   -- 중거리 공격이 칠 자리를 정한 때부터 맞았다는 알림을 받아 주는 시간
local AIM_LAG   = 4      -- 맞은 사람의 서버 좌표가 겨눈 자리에서 이만큼 벗어나도 받아 준다 (칸). 서버 좌표는 마지막 패킷 값이라 뒤처진다
local GLASS_DIST = C.STING_MAX + 8   -- 깨는 창문이 서버가 아는 스콜피아 자리에서 이보다 멀면 거절한다 (칸). 서버 좌표가 뒤처지는 만큼 넉넉하게
local _sting = {}        -- [zid] = { t, x, y, who, pid, fin }  쏘고 있는 스팅 (MP)
local _last = {}         -- [zid] = { clip, t, wall }  wall = 이 내려찍기로 이미 부쉈다
local _counter = {}      -- [zid] = { t, hit = { [플레이어 이름] = true } }  최근 반격 (MP). 찌른 직후 죽어도 피해가 들어가게 사망 때 지우지 않는다
local _mid = {}          -- [zid] = { t, clip, x, y, hit = { [플레이어 이름] = true } }  칠 자리를 정한 중거리 공격 (MP). 사망 때 지우지 않는 까닭은 위와 같다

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

-- ms 보다 오래된 기록을 지운다
local function purge(list, t, ms)
    local old = {}
    for id, c in pairs(list) do
        if t - c.t > ms then old[#old + 1] = id end
    end
    for _, id in ipairs(old) do list[id] = nil end
end

local function openCounter(zid, t)
    purge(_counter, t, STAB_MS)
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
-- what = 로그에 쓸 이름
-- r = { health = 깎을 체력, parts = 상처가 날 수 있는 부위, deep = 깊은 상처 확률(%), scratch = 긁힘 확률(%), armor = true 면 옷이 상처를 막을 수 있다 }
--   깊은 상처도 긁힘도 아니면 찢어진 상처다. 옷이 막는 방법은 바닐라 좀비의 할퀴기와 같다(BodyDamage.AddRandomDamageFromZombie):
--   그 부위 옷의 긁힘 방어도(%)만큼 상처가 막히고 옷이 찢어질 수 있다. 막혀도 체력은 깎인다
local function hurt(p, what, r)
    local who = tostring(p:getUsername())
    if (p:isGodMod() or KnoxProtect.safe(p)) or p:isInvincible() then
        print(LOG .. what .. " hurt skipped (god) player=" .. who)
        return
    end
    local bd = p:getBodyDamage()
    local before = bd:getOverallBodyHealth()
    local name = r.parts[ZombRand(#r.parts) + 1]
    local part = bd:getBodyPart(BodyPartType[name])
    local roll, deep = ZombRand(100), r.deep or 0
    local kind = roll < deep and "deep" or roll < deep + (r.scratch or 0) and "scratch" or "cut"
    local def = "-"
    if r.armor then
        local idx = BodyPartType.ToIndex(BodyPartType[name])
        local blood = BloodBodyPartType.FromIndex(idx)
        local defense, droll = p:getBodyPartClothingDefense(idx, false, false), ZombRand(100)
        def = string.format("%d/%.0f", droll, defense)
        if droll < defense then
            kind = "blocked"
            p:addHoleFromZombieAttacks(blood, true)
        else
            p:addHole(blood, true)
        end
        p:syncVisuals()
    end
    if kind == "deep" then
        part:generateDeepWound()
    elseif kind == "scratch" then
        part:setScratched(true, true)   -- 둘째 true = 좀비 감염 없음
    elseif kind == "cut" then
        part:setCut(true, true)
    end
    bd:ReduceGeneralHealth(r.health)
    for i = 0, BodyPartType.ToIndex(BodyPartType.MAX) - 1 do
        KnoxBody.syncPart(bd:getBodyPart(BodyPartType.FromIndex(i)))
    end
    bd:calculateOverallHealth()
    print(LOG .. what .. " hurt player=" .. who .. " injury=" .. kind .. ":" .. name .. " roll=" .. roll .. " def=" .. def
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
    hurt(player, "counter", { health = C.COUNTER_HEALTH, parts = C.COUNTER_PARTS, deep = C.COUNTER_DEEP })
end

-- ── 스팅 ────────────────────────────────────────────────────────────────────
local function hurtSting(player)
    hurt(player, "sting", { health = C.STING_HEALTH, parts = C.STING_PARTS, deep = C.STING_DEEP })
end

local function hurtSlash(player)
    hurt(player, "sting slash", { health = C.SLASH_HEALTH, parts = C.SLASH_PARTS, deep = C.SLASH_DEEP, armor = true })
end

local function hurtMid(player, clip)
    hurt(player, string.lower(clip), { health = C.MID_HEALTH, parts = C.MID_PARTS, scratch = C.MID_SCRATCH, armor = true })
end

-- 보낸 사람 가까이에 있는 살아 있는 스콜피아인지. 아니면 nil, 이유
local function scorpiaNear(player, zid)
    local z = zid and findZombie(zid)
    if not C.isScorpia(z) or z:isDead() then return nil, "not a live scorpia" end
    local dx, dy = z:getX() - player:getX(), z:getY() - player:getY()
    if dx * dx + dy * dy > MAX_DIST * MAX_DIST then return nil, "too far" end
    return z, nil
end

-- 스파이크가 지나간 닫힌 유리창을 깬다. 집 경보는 바닐라 좀비가 깼을 때와 같은 샌드박스 설정을 따른다. 반환: 못 깬 이유
local function breakGlass(a)
    local x, y, fz = tonumber(a.x), tonumber(a.y), tonumber(a.z)
    if not x or not y or not fz then return "bad args" end
    local win = C.glassAt(x, y, fz, a.north == true)
    if not win then return "no closed window there" end
    win:smashWindow(false, SandboxVars.ZombieLore.TriggerHouseAlarm == true)
    return nil
end

local STEP = {}

function STEP.StingWarn(player, zid, a)
    local z, why = scorpiaNear(player, zid)
    if not z then return why end
    local skip = tonumber(a.skip)   -- 콤보라 워닝을 줄였다
    if skip and (skip < 0 or skip > C.COMBO_SKIP_MS) then return "bad args" end
    sendServerCommand(C.NET, "StingWarn", { zid = zid, skip = skip })
    return nil, skip and string.format("combo skip=%dms", math.floor(skip)) or nil
end

function STEP.StingPierce(player, zid, a)
    local z, why = scorpiaNear(player, zid)
    if not z then return why end
    local dx, dy, d = tonumber(a.dx), tonumber(a.dy), tonumber(a.d)
    if not dx or not dy or not d or d < 0 or d > C.STING_MAX + 0.01 then return "bad args" end
    _sting[zid] = { t = KnoxClock.now(), x = z:getX() + dx * d, y = z:getY() + dy * d }
    sendServerCommand(C.NET, "StingPierce", { zid = zid, dx = dx, dy = dy, d = d, low = a.low == true })
    return nil, string.format("aim=%.1f,%.1f d=%.1f", _sting[zid].x, _sting[zid].y, d)
end

function STEP.StingAim(player, zid, a)
    local s = zid and _sting[zid]
    if not s then return "no sting" end
    if s.who then return "already caught " .. s.who end
    if KnoxClock.now() - s.t > AIM_MS then return "too late" end
    local z, why = scorpiaNear(player, zid)
    if not z then return why end
    local dx, dy, d = tonumber(a.dx), tonumber(a.dy), tonumber(a.d)
    if not dx or not dy or not d or d < 0 or d > C.STING_MAX + 0.01 then return "bad args" end
    s.x, s.y = z:getX() + dx * d, z:getY() + dy * d
    sendServerCommand(C.NET, "StingAim", { zid = zid, dx = dx, dy = dy, d = d, low = a.low == true })
    return nil, string.format("aim=%.1f,%.1f d=%.1f low=%s", s.x, s.y, d, tostring(a.low == true))
end

function STEP.StingGlass(player, zid, a)
    local s = zid and _sting[zid]
    if not s then return "no sting" end
    if KnoxClock.now() - s.t > STING_MS then return "too late" end
    local z, why = scorpiaNear(player, zid)
    if not z then return why end
    local x, y = tonumber(a.x), tonumber(a.y)
    if not x or not y then return "bad args" end
    local dx, dy = x - z:getX(), y - z:getY()
    if dx * dx + dy * dy > GLASS_DIST * GLASS_DIST then return "window too far" end
    return breakGlass(a), string.format("at=%d,%d,%s north=%s", x, y, tostring(a.z), tostring(a.north))
end

function STEP.StingHit(player, zid, a)
    local s = zid and _sting[zid]
    if not s then return "no sting" end
    if s.who then return "already caught " .. s.who end
    if KnoxClock.now() - s.t > STING_MS then return "too late" end
    if player:isDead() then return "dead" end
    local ox, oy = player:getX() - s.x, player:getY() - s.y
    if ox * ox + oy * oy > AIM_LAG * AIM_LAG then return string.format("server position %.1f tiles off", math.sqrt(ox * ox + oy * oy)) end
    local x, y, dx, dy, d, cap = tonumber(a.x), tonumber(a.y), tonumber(a.dx), tonumber(a.dy), tonumber(a.d), tonumber(a.cap)
    if not x or not y or not dx or not dy or not d or not cap or cap < 0 or cap > C.STING_DRAG then return "bad args" end
    s.who, s.pid = tostring(player:getUsername()), player:getOnlineID()
    s.fin = a.fin == true and d <= C.STING_MELEE
    hurtSting(player)
    sendServerCommand(C.NET, "StingDrag", { zid = zid, pid = s.pid, x = x, y = y, dx = dx, dy = dy, d = d, cap = cap, fin = s.fin, low = a.low == true, roll = a.roll == true })
    return nil, string.format("d=%.1f cap=%.1f fin=%s low=%s roll=%s", d, cap, tostring(s.fin), tostring(a.low == true), tostring(a.roll == true))
end

function STEP.StingSlash(player, zid, a)
    local s = zid and _sting[zid]
    if not s or s.pid ~= player:getOnlineID() then return "not caught" end
    if not s.fin then return "no finisher for this sting" end
    if KnoxClock.now() - s.t > STING_MS then return "too late" end
    _sting[zid] = nil
    if player:isDead() then return "dead" end
    hurtSlash(player)
    return nil
end

function STEP.StingFree(player, zid, a)
    local s = zid and _sting[zid]
    if not s or s.pid ~= player:getOnlineID() then return "not caught" end
    _sting[zid] = nil
    sendServerCommand(C.NET, "StingFree", { zid = zid, pid = s.pid, ms = tonumber(a.ms) or 0, why = tostring(a.why) })
    return nil, "ms=" .. tostring(a.ms) .. " why=" .. tostring(a.why)
end

function STEP.StingDrop(player, zid, a)
    if not zid then return "bad args" end
    _sting[zid] = nil
    sendServerCommand(C.NET, "StingDrop", { zid = zid, why = tostring(a.why) })
    return nil, "why=" .. tostring(a.why)
end

-- ── 중거리 공격 ─────────────────────────────────────────────────────────────
function STEP.MidAim(player, zid, a)
    local z, why = scorpiaNear(player, zid)
    if not z then return why end
    local clip, dx, dy, d = tostring(a.clip), tonumber(a.dx), tonumber(a.dy), tonumber(a.d)
    if not C.isMid(clip) or not dx or not dy or not d or d < 0 or d > C.MID_MAX + 0.01 then return "bad args" end
    local t = KnoxClock.now()
    purge(_mid, t, MID_MS)
    _mid[zid] = { t = t, clip = clip, x = z:getX() + dx * d, y = z:getY() + dy * d, hit = {} }
    sendServerCommand(C.NET, "MidAim", { zid = zid, clip = clip, dx = dx, dy = dy, d = d })
    return nil, string.format("aim=%.1f,%.1f d=%.1f", _mid[zid].x, _mid[zid].y, d)
end

function STEP.MidHit(player, zid, a)
    local s = zid and _mid[zid]
    if not s then return "no attack" end
    if KnoxClock.now() - s.t > MID_MS then return "too late" end
    if player:isDead() then return "dead" end
    local who = tostring(player:getUsername())
    if s.hit[who] then return "already hit" end
    local ox, oy = player:getX() - s.x, player:getY() - s.y
    if ox * ox + oy * oy > AIM_LAG * AIM_LAG then return string.format("server position %.1f tiles off", math.sqrt(ox * ox + oy * oy)) end
    s.hit[who] = true
    hurtMid(player, s.clip)
    -- 밀려나는 자리는 맞은 본인이 정한 값을 그대로 전한다. 숫자가 이상하면 빼고 전한다 (다른 화면에서 안 밀려날 뿐이다)
    local x, y, dx, dy, dist = tonumber(a.x), tonumber(a.y), tonumber(a.dx), tonumber(a.dy), tonumber(a.dist)
    if not (x and y and dx and dy and dist) or dist < 0 or dist > C.MID_THROW_TO then x, y, dx, dy, dist = nil, nil, nil, nil, nil end
    sendServerCommand(C.NET, "MidHit", { zid = zid, pid = player:getOnlineID(), x = x, y = y, dx = dx, dy = dy, dist = dist })
    return nil
end

-- ── 두드리기 대신 내려찍기 ──────────────────────────────────────────────────
-- 보는 쪽 면의 맨 앞 장애물 하나만 부순다 (12-31 사용자 결정. 바리케이드를 친 문이면 바리케이드 먼저, 다음 한 방에 문)
local function breakWall(z, dx, dy)
    local ok, res = pcall(KnoxSlammer.breakFront, z, dx, dy)   -- server/KnoxSlammerServer.lua
    print(LOG .. "wall slam hit zid=" .. tostring(z:getOnlineID()) .. string.format(" at=%.2f,%.2f dir=%.2f,%.2f", z:getX(), z:getY(), dx, dy)
        .. (ok and " " or " ERROR ") .. tostring(res))
end

-- z 는 SP 에서만 온다. MP 는 시작을 알려 온 내려찍기 하나에 한 번만 받는다
function C.onWall(player, zid, dx, dy, z)
    if not z then
        local why, last = nil, zid and _last[zid]
        z, why = scorpiaNear(player, zid)
        if not why then
            if not dx or not dy then
                why = "bad args"
            elseif not last or last.clip ~= "Slam" or KnoxClock.now() - last.t > MID_MS then
                why = "no slam"
            elseif last.wall then
                why = "already hit"
            end
        end
        if why then
            print(LOG .. "wall slam rejected: " .. why .. " zid=" .. tostring(zid) .. " by=" .. tostring(player:getUsername()))
            return
        end
        last.wall = true
    end
    breakWall(z, dx, dy)
end

-- 로그에 쓰는 이름: StingPierce -> "sting pierce", MidAim -> "lash aim" / "slam aim"
local function stepName(step, args)
    if string.sub(step, 1, 3) == "Mid" then return string.lower(tostring(args["clip"]) .. " " .. string.sub(step, 4)) end
    return "sting " .. string.lower(string.sub(step, 6))
end

-- SP 는 이 함수를 직접 부른다: 할 일은 피해와 창문 깨기뿐이다
function C.onSting(player, step, args)
    if not isServer() then
        if player:isDead() then return end
        if step == "StingHit" then
            hurtSting(player)
        elseif step == "StingSlash" then
            hurtSlash(player)
        elseif step == "MidHit" then
            hurtMid(player, args.clip)
        elseif step == "StingGlass" then
            local why = breakGlass(args)
            print(LOG .. "sting glass" .. (why and " rejected: " .. why or " broken"))
        end
        return
    end
    local fn = STEP[step]
    if not fn then return end
    local zid = tonumber(args["zid"])
    local why, note = fn(player, zid, args)
    print(LOG .. stepName(step, args) .. (why and " rejected: " .. why or "") .. " zid=" .. tostring(zid) .. " by=" .. tostring(player:getUsername()) .. " " .. (note or ""))
end

Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= C.NET or not player or not args then return end
    if command == "Start" then
        onStart(player, args)
    elseif command == "Stab" then
        C.onStab(player, tonumber(args["zid"]), nil)
    elseif command == "Wall" then
        C.onWall(player, tonumber(args["zid"]), tonumber(args["dx"]), tonumber(args["dy"]), nil)
    else
        C.onSting(player, command, args)
    end
end)

Events.OnZombieDead.Add(function(z)
    _last[z:getOnlineID()] = nil
    _sting[z:getOnlineID()] = nil
end)
