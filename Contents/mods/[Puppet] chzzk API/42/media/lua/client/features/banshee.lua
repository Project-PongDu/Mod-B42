-- 밴시(비명 특수좀비) 클라 로직 (B42). 규칙·권위 분리는 shared/PongDuBanshee.lua 머리 주석.
--
--   M.update(z) : mutantspawn.lua applyMutant 가 밴시마다 매 좀비 업데이트에 부른다(모든 클라).
--                 느린 달리기 변수 세우기, 포효 진행, (소유 클라만) 비명 트리거 판단.
--   OnServerCommand Scream : 다른 클라가 소유한 밴시의 비명을 이 클라에서 재생(소리·모션·전달).
--   OnZombieDead : 단말마 소리(모든 클라), SP 면 월드사운드까지.
require "PongDuBanshee"
require "PongDuSlammer"
local B     = PongDuBanshee
local SLAM  = PongDuSlammer
local aggro = require("features/aggro")
local LOG   = "[PongDu][Banshee] "

local M = {}

local _st   = {}   -- [키] = { hadPlayer, sampleT, sampleD, saw, lastScream, nextFlee }  소유 클라 트리거 상태
local _roar = {}   -- [키] = { z, t0, held, t }  포효 재생 중 (모든 클라)

local function zkey(z)
    if isClient() or isServer() then return z:getOnlineID() end
    return z
end

local function isOwner(z)
    if isClient() then return not z:isRemoteZombie() end
    return true
end

local function stateOf(z)
    return SLAM.normState(z:getCurrentActionContextStateName())
end

local function playerTarget(z)
    local t = z:getTarget()
    if t and instanceof(t, "IsoPlayer") and not t:isDead() and t:getCurrentSquare() then return t end
    return nil
end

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

-- ── 비명 소리 ────────────────────────────────────────────────────────────────
-- playSound 는 클라 로컬 재생이라 각 클라가 각자 낸다.
local function playScream(z)
    local p = getPlayer()
    if p and p:hasTrait(CharacterTrait.DEAF) then return end
    local name = B.SOUNDS[ZombRand(#B.SOUNDS) + 1]
    local ok, err = pcall(function() z:playSound(name) end)
    if not ok then
        print(LOG .. "scream sound failed zid=" .. tostring(z:getOnlineID()) .. " err=" .. tostring(err))
    end
end

-- ── 표적 위치 전달 (스크리머 시절 그대로) ─────────────────────────────────────
-- 비명을 들은 자기 소유 좀비에게 "그 순간의" 플레이어 위치를 한 번 알린다 (aggro.nudgeOnce):
--   모두      = pathToSound 로 비명 시점의 플레이어 좌표로 유인
--   18타일 이내 = 추가로 spotted(target,false) 비강제 스팟 → 성공하면 엔진 추격 인계
-- 좀비는 소유 클라 권한이라 각 클라가 자기 소유 좀비만 고른다 → 모든 클라에서 돈다(서버 패킷 추가 없음).
--
-- 비명 청각 판정: WorldSoundManager.getSoundAttract(B42.21 :347) 재현.
-- 3D 거리(z 는 3배 가중) <= 반경 x 좀비별 청각 배율(착용 장비·날씨 포함),
-- 방이 다르면 x1.2, 한쪽이 실외면 추가 x1.4 감쇠 후 1 미만이면 들은 것.
local function heardScream(z, sx, sy, sz, sq0, wsm)
    local mult = 1.0
    pcall(function() mult = wsm:getHearingMultiplier(z) end)
    local r = B.SCREAM_RADIUS * mult
    local dx = z:getX() - sx
    local dy = z:getY() - sy
    local dz = (z:getZ() - sz) * 3.0
    local f = (dx * dx + dy * dy + dz * dz) / (r * r)
    if f > 1 then return false end
    local sq1 = z:getCurrentSquare()
    if sq0 and sq1 then
        local r0 = sq0:getRoom()
        local r1 = sq1:getRoom()
        if r0 ~= r1 then
            f = f * 1.2
            if r0 == nil or r1 == nil then f = f * 1.4 end
        end
    end
    return f < 1
end

-- 비명을 들은 자기 소유 좀비 목록.
-- 제외: 밴시 본인, 이미 표적이 있는 좀비(다른 대상을 쫓는 중), 원격 좀비,
-- 죽은척(fakeDead)/무력화(useless) 좀비.
local function collectScreamListeners(banshee)
    local list = {}
    local cell = getCell()
    local zlist = cell and cell:getZombieList()
    if not zlist then return list end
    local wsm = getWorldSoundManager()
    local sx = math.floor(banshee:getX())
    local sy = math.floor(banshee:getY())
    local sz = math.floor(banshee:getZ())
    local sq0 = banshee:getCurrentSquare()
    for i = 0, zlist:size() - 1 do
        local z = zlist:get(i)
        if z and z ~= banshee and not z:isDead() and z:getTarget() == nil
            and not z:isFakeDead() and not z:isUseless() then
            local remote = false
            pcall(function() remote = PongDuZombieId.IsRemote(z) end)
            if not remote and heardScream(z, sx, sy, sz, sq0, wsm) then
                list[#list + 1] = z
            end
        end
    end
    return list
end

local function propagate(banshee, target, why)
    if not target then return end
    local ok, list = pcall(collectScreamListeners, banshee)
    if not ok then
        print(LOG .. "listener scan error: " .. tostring(list))
        return
    end
    local nS, nL = 0, 0
    for i = 1, #list do
        local r = aggro.nudgeOnce(list[i], target)
        if r == "spotted" then nS = nS + 1 elseif r == "lure" then nL = nL + 1 end
    end
    print(LOG .. "propagate zid=" .. tostring(banshee:getOnlineID()) .. " why=" .. tostring(why)
        .. " targetPid=" .. tostring(target:getOnlineID())
        .. " heard=" .. tostring(#list) .. " spotted=" .. tostring(nS) .. " lureOnly=" .. tostring(nL))
end

-- 월드사운드: 표적 플레이어 좌표에 낸다(밴시 자리에 내면 들은 좀비가 밴시 쪽으로 다시 경로를 튼다,
-- 가상 좀비에도 먹힌다). 소스를 nil 로 낸다: 소스가 좀비면 sourceIsZombie 가 서서 좀비가 전부 무시한다
-- (WorldSoundManager.java:615). MP 는 소유 클라 한 곳에서만 낸다(서버가 가상 좀비에 적용하고 중계).
local function worldSound(z, target, why)
    local src, at = z, "banshee"
    if target then src, at = target, "target" end
    local x, y, zz = math.floor(src:getX()), math.floor(src:getY()), math.floor(src:getZ())
    addSound(nil, x, y, zz, B.SCREAM_RADIUS, B.SCREAM_VOLUME)
    print(LOG .. "world sound zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why)
        .. " at=" .. at .. " " .. tostring(x) .. "," .. tostring(y) .. " radius=" .. tostring(B.SCREAM_RADIUS))
end

-- ── 포효 모션 ────────────────────────────────────────────────────────────────
local function faceTo(z, t)
    local dx, dy = t:getX() - z:getX(), t:getY() - z:getY()
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.001 then return end
    z:setTargetAndCurrentDirection(dx / len, dy / len)
end

local function endRoar(k, e, why)
    _roar[k] = nil
    local z = e.z
    if z then
        z:setVariable(B.VAR_ROAR, false)
        z:clearVariable(B.VAR_PROGRESS)
    end
    local how = "-"
    if e.held and z and not z:isDead() and not z:isOnFloor() and not z:isKnockedDown() and SLAM.resumeVanilla then
        local raw, h = SLAM.resumeVanilla(z)
        how = tostring(raw) .. " -> " .. tostring(h)
    end
    print(LOG .. "roar end zid=" .. tostring(z and z:getOnlineID()) .. " why=" .. tostring(why)
        .. " held=" .. tostring(e.held) .. " resume=" .. how)
end

local function startRoar(z, t)
    local k = zkey(z)
    if _roar[k] then return end
    _roar[k] = { z = z, t0 = getTimestampMs(), held = false, t = t }
    z:setVariable(B.VAR_PROGRESS, 0)
    z:setVariable(B.VAR_ROAR, true)
end

local function roarTick(z, k)
    local e = _roar[k]
    if not e then return end
    e.z = z
    local el = getTimestampMs() - e.t0
    if el >= B.ROAR_MS then
        endRoar(k, e, "done")
        return
    end
    -- 애니 변수는 다른 코드나 좀비 재로드로 지워질 수 있어 계속 세운다
    z:setVariable(B.VAR_PROGRESS, (el / B.ROAR_MS) * B.ROAR_CLIP_END)
    if not z:getVariableBoolean(B.VAR_ROAR) then z:setVariable(B.VAR_ROAR, true) end
    if not isOwner(z) then
        e.held = false   -- 소유권이 넘어가면 새 소유 클라 몫
        return
    end
    local st = stateOf(z)
    if z:isOnFloor() or z:isKnockedDown() or not B.HOLD_STATES[st or ""] then
        -- 맞아서 비틀거리거나 넘어짐 등 다른 상태로 넘어감: 바닐라가 끝내게 손을 뗀다
        e.held = false
        endRoar(k, e, "interrupted state=" .. tostring(st))
        return
    end
    if SLAM.holdAI and SLAM.holdAI(z) then
        e.held = true
    elseif not e.holdFailLogged then
        e.holdFailLogged = true
        print(LOG .. "hold unavailable zid=" .. tostring(z:getOnlineID()))
    end
    if e.t and not e.t:isDead() then faceTo(z, e.t) end
end

-- ── 비명 한 번 ───────────────────────────────────────────────────────────────
-- owner: 이 클라가 결정한 비명이면 true (월드사운드는 소유 클라만)
local function doScream(z, why, target, motion, owner)
    playScream(z)
    if motion then startRoar(z, target) end
    propagate(z, target, why)
    if owner then worldSound(z, target, why) end
    print(LOG .. "scream zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why)
        .. " motion=" .. tostring(motion) .. " owner=" .. tostring(owner)
        .. " state=" .. tostring(z:getCurrentActionContextStateName())
        .. " target=" .. tostring(target and target:getUsername()))
end

-- ── 소유 클라 트리거 ──────────────────────────────────────────────────────────
local function decide(z, k)
    local s = _st[k]
    if not s then s = {}; _st[k] = s end
    local t = playerTarget(z)
    if not t then
        s.hadPlayer, s.sampleD, s.saw = false, nil, nil
        return
    end
    local now = getTimestampMs()
    local dx, dy = t:getX() - z:getX(), t:getY() - z:getY()
    local d = math.sqrt(dx * dx + dy * dy)
    local st = stateOf(z)
    local busy = _roar[k] ~= nil or z:isOnFloor() or z:isKnockedDown() or z:isFakeDead()
    local near = d <= B.NEAR_DIST or st == "attack"
    local why, detail = nil, nil
    if not s.hadPlayer then
        s.hadPlayer, s.sampleT, s.sampleD, s.saw = true, now, d, z:CanSee(t)
        s.chaseT0, s.chaseD0 = now, d
        if near or busy then
            print(LOG .. "spot skipped zid=" .. tostring(z:getOnlineID()) .. " near=" .. tostring(near)
                .. " busy=" .. tostring(busy) .. string.format(" dist=%.1f", d))
        else
            why, detail = "spot", string.format("dist=%.1f", d)
        end
    elseif now - (s.sampleT or 0) >= B.SAMPLE_MS then
        local saw = z:CanSee(t)
        local away = d >= B.FLEE_DIST and s.sampleD ~= nil and d > s.sampleD + B.FLEE_GROW
        local lost = s.saw == true and not saw
        local prevD = s.sampleD
        s.sampleT, s.sampleD, s.saw = now, d, saw
        -- chase 기준점: 근접·다른 동작 중이거나 CHASE_CLOSE 칸 이상 좁혔으면 지금으로 다시 잡는다
        if near or busy or s.chaseD0 == nil or d <= s.chaseD0 - B.CHASE_CLOSE then
            s.chaseT0, s.chaseD0 = now, d
        end
        if (away or lost) and not near and not busy and now >= (s.nextFlee or 0) then
            why = "flee"
            detail = (away and "away" or "lost sight") .. string.format(" dist=%.1f prev=%.1f", d, prevD or -1)
        elseif now - s.chaseT0 >= B.CHASE_WINDOW_MS then
            why = "chase"
            detail = string.format("dist=%.1f from=%.1f over=%dms", d, s.chaseD0, now - s.chaseT0)
        end
    end
    if not why then return end
    if s.lastScream and now - s.lastScream < B.MIN_GAP_MS then
        print(LOG .. why .. " skipped (min gap) zid=" .. tostring(z:getOnlineID()) .. " " .. tostring(detail))
        return
    end
    s.lastScream = now
    s.chaseT0, s.chaseD0 = now, d   -- 어떤 비명이든 지르면 chase 기준점을 다시 잡는다
    if why == "flee" then
        s.nextFlee = now + B.FLEE_COOLDOWN_MIN + ZombRand(B.FLEE_COOLDOWN_MAX - B.FLEE_COOLDOWN_MIN + 1)
    end
    local motion = B.HOLD_STATES[st or ""] == true
    print(LOG .. "trigger zid=" .. tostring(z:getOnlineID()) .. " why=" .. why .. " " .. tostring(detail)
        .. " state=" .. tostring(st) .. " motion=" .. tostring(motion))
    doScream(z, why, t, motion, true)
    if isClient() then
        sendClientCommand(B.NET, "Scream", { zid = z:getOnlineID(), why = why, tid = t:getOnlineID(), motion = motion })
    end
end

-- ── 뛰좀 저절로 넘어지기 막기 ──────────────────────────────────────────────────
-- 바닐라 IsoZombie.updateZombieTripping(:3515): 뛰좀(speedType 1)이 표적을 쫓는 동안 소유 쪽에서
-- 매 틱 1/750(프레임 보정) 확률로 BumpType="trippingFromSprint" 를 세워 넘어진다. 밴시는 느려서
-- 쫓는 시간이 길어 더 자주 걸린다. 이 값은 super.update() 뒤에 세워지고 OnZombieUpdate 는 다음
-- 프레임 super.update()(애니 상태 전이) 앞에 돌므로, 여기서 지우면 넘어짐 상태로 안 넘어간다.
-- 다른 BumpType(stagger·pushed 등 맞거나 밀린 경우)은 건드리지 않는다.
local function cancelSprintTrip(z)
    if z:getBumpType() ~= "trippingFromSprint" then return end
    z:setBumpType("")
    print(LOG .. "sprint trip cancelled zid=" .. tostring(z:getOnlineID())
        .. " state=" .. tostring(z:getCurrentActionContextStateName()))
end

function M.update(z)
    -- 느린 달리기 노드 조건·속도 (애니 변수는 네트워크로 안 가서 모든 클라가 매 틱 세운다)
    z:setVariable(B.VAR_SELF, true)
    z:setVariable(B.VAR_SPEED, B.SPEED)
    z:setVariable(B.VAR_LUNGE, B.LUNGE_SPEED)
    cancelSprintTrip(z)
    local k = zkey(z)
    roarTick(z, k)
    if isOwner(z) then decide(z, k) end
end

-- 다른 종류로 (재)초기화될 때 남은 밴시 변수를 지운다 (mutantspawn.lua initMutant)
function M.clearVars(z)
    z:setVariable(B.VAR_SELF, false)
    z:setVariable(B.VAR_ROAR, false)
end

-- ── 서버 중계 수신 (MP, 비소유 클라) ───────────────────────────────────────────
Events.OnServerCommand.Add(function(module, command, args)
    if module ~= B.NET or command ~= "Scream" then return end
    local zid = tonumber(args and args["zid"])
    local z = zid and findZombie(zid)
    if not z or z:isDead() then
        print(LOG .. "relay ignored: zombie not here zid=" .. tostring(zid))
        return
    end
    if not B.isBanshee(z) then
        print(LOG .. "relay ignored: not banshee zid=" .. tostring(zid))
        return
    end
    local tid = tonumber(args["tid"])
    local t = tid and getPlayerByOnlineID(tid) or nil
    if t and t:isDead() then t = nil end
    doScream(z, args["why"], t, args["motion"] == true, false)
end)

-- ── 단말마 (죽음의 메아리) ─────────────────────────────────────────────────────
Events.OnZombieDead.Add(function(z)
    if not B.isBanshee(z) then return end
    local k = zkey(z)
    _st[k] = nil
    _roar[k] = nil
    local t = playerTarget(z)
    playScream(z)
    propagate(z, t, "death")
    if not isClient() and not isServer() then
        worldSound(z, t, "death")   -- SP. MP 는 서버(PongDuBansheeServer.lua)가 낸다
    end
    print(LOG .. "death scream zid=" .. tostring(z:getOnlineID()) .. " target=" .. tostring(t and t:getUsername()))
end)

return M
