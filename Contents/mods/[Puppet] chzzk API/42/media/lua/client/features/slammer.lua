-- 슬래머(돌진 특수좀비) 클라 처리. 설계는 shared/PongDuSlammer.lua 머리 주석 참고.
--
-- 서버가 방송한 단계를 받아 모든 클라가 자기 쪽 좀비에 애니메이션 단계 변수를 세운다.
-- 그 위에 클라 역할에 따라:
--   * 소유 클라(MP 에서 isRemoteZombie()=false, SP 는 항상):
--       warn/sprint/recovery 동안 AI 이동을 멈추고(바닐라 no-op 상태 S.HOLD_STATE 로 전환),
--       방향은 원본과 같이: warn 은 대상을 계속 바라보고(TRACK_TARGET), sprint 는 시작 순간 이 클라에서
--       본 대상 쪽으로 한 번 잡아 유지하고, recovery 는 들어올 때 방향을 유지한다(LOCK_ON_ENTER).
--       돌진 이동은 sprint 노드 클립(원본 Zombie_PongDuSlammer_Sprint)의 루트모션.
--       단, 고정은 애니메이션 상태가 S.HOLD_STATES 에 있을 때만 한다. 울타리 넘기 등 다른 상태면
--       손을 떼고(바닐라 AI 상태로 되돌림) 그 상태가 끝나기를 기다린다. 이걸 무시하고 고정하면
--       애니메이션은 climbfence 인데 AI 는 다른 상태가 되어 그 자세로 영영 굳는다.
--       sprint 중 벽·문·울타리·차량에 막히면(isCollidedThisFrame: 칸 경계 충돌만 서고 캐릭터 충돌은
--       안 섬, IsoMovingObject.java:1158) 부딪힌 칸과 방향을 서버에 Crash 로 보고한다.
--       차량이면 주변 칸에서 찾은 차 id(vid)를 같이 보낸다. 방향 플래그가 없으면 돌진 주축 방향으로 보낸다.
--       crash 단계를 받으면 넘어진다.
--   * 모든 클라: sprint 중 자기 로컬 플레이어가 슬래머와 몸이 부딪히면(OnCharacterCollide, 원본과 같음)
--     그 플레이어를 넘어뜨리고(바닐라 스프린터 충돌과 같은 호출 순서, IsoGameCharacter.java:14828~14842)
--     서버에 Hit 를 보고한다. 돌진은 멈추지 않으므로 같은 돌진에 여러 명이 맞을 수 있다(플레이어마다 1번).
--   * 모든 클라: warn 을 받으면 예고음(원본 사운드)을 원본과 같이 좀비 목소리 채널(playVocals)로 내고
--     예고 동안 바닐라 좀비 울음(zombie.vocalEvent)을 끈다. 단계가 바뀌면 예고음을 멈춘다
--     (원본 PZM_ActionPresentation PZM_applyPhaseVocal/PZM_suppressVanillaVocal).
--     예고 클립 재생 위치는 S.VAR_PROGRESS 로 넘긴다(원본 ActionProgress).
--   * 소유 클라: 돌진 단계가 아닐 때 낮은 울타리는 넘지 않고 해머링으로 치고, 막혀 멈추면 대상 쪽 면을 친다
--     (아래 '낮은 울타리·막힘 해머링' 절). 해머링 중엔 주먹이 닿는 시각마다 서버에 ThumpHit 를 보낸다.
--   * 모든 클라: 서버가 ThumpBroken(해머링으로 대상 파괴)을 보내면 꼬리 클립을 끝까지 튼다.
--     소유 클라는 그동안 제자리에 고정한다(아래 '해머링 타격 보고·꼬리 클립' 절).
--   * 소유 클라: sprint 중 자기 쪽 위치로 S.CHARGE_DISTANCE 칸을 가면 서버에 Arrive 를 보내고
--     바로 recovery 로 넘어간다(서버 위치는 늦게 따라와 서버만 재면 한참 더 간다).

require "PongDuSlammer"

local S  = PongDuSlammer
local PH = S.PH
local LOG = "[PongDu][Slammer] "

local CRASH_GRACE_MS   = 50     -- sprint 시작 직후 이 시간 동안은 충돌을 보지 않는다 (원본 첫 검사 3틱)
local SAFETY_MS        = 8000   -- 단계 통지가 끊겼을 때 스스로 풀리는 시간
local SPRINT_LOG_MS    = 500
local WATCH_MS         = 6000   -- 돌진이 끝난 뒤 애니메이션·AI 상태 어긋남을 감시하는 시간
local WATCH_LOG_MS     = 1000

-- AI 상태와 짝이 맞아야 끝나는 애니메이션 상태. 돌진이 끝난 뒤 이 상태인데 AI 가
-- 다른 상태면 그 자세로 굳으므로 짝을 맞춰 준다.
local RESYNC_STATES = { climbfence = true, climbwindow = true }

local FALL_VAR_MIN_MS  = 500    -- 넘어짐 변수는 최소 이만큼 유지 (bumped 진입 전 지우지 않게)
local FALL_VAR_MAX_MS  = 6000   -- 넘어짐 변수 최대 유지 시간

local _fallVar = {}   -- [IsoPlayer] = 켠 시각 (넘어짐 변수 정리용)
local _pendingKnock = {}  -- [IsoZombie] = { zid, t } 넘기(climbfence)를 끝낸 뒤 넘어뜨릴 슬래머
local _pendingChase = {}  -- [IsoZombie] = { t = 등록 시각, from = "attack"|"face-target" }  해제 뒤 idle 로 떨어지면 다시 쫓게 할 슬래머
local KNOCK_WAIT_MS = 1000
local CHASE_WAIT_MS = 3000   -- face-target 은 대상 쪽으로 다 돌아야 idle 로 넘어가므로 attack 보다 오래 걸릴 수 있다
local _act   = {}   -- [키] = { z, zid, ph, seq, dx, dy, t0, held, hitLocal, crashSent, lastLog, lx, ly, policy }
local _watch = {}   -- [키] = { z, zid, untilMs, lastLog }

local function keyOf(zid, z)
    if isClient() then return zid end
    return z
end

local function isOwner(z)
    if isClient() then return not z:isRemoteZombie() end
    return true
end

local function findZombie(zid)
    local cell = getCell()
    if not cell then return nil end
    local list = cell:getZombieList()
    for i = 0, list:size() - 1 do
        local z = list:get(i)
        if z and z:getOnlineID() == zid then return z end
    end
    return nil
end

-- ── 이동 고정 (소유 클라) ─────────────────────────────────────────────────────
local function hold(e)
    local z = e.z
    local hs = z:tryGetAIState(S.HOLD_STATE)
    if not hs then
        if not e.holdFailLogged then
            e.holdFailLogged = true
            print(LOG .. "hold state unavailable zid=" .. tostring(e.zid))
        end
        return
    end
    if not e.held then
        local pfb = z:getPathFindBehavior2()
        if pfb then pfb:cancel() end
        z:setPath2(nil)
        e.held = true
    end
    if z:getCurrentState() ~= hs then
        z:changeState(hs)
    end
end

local function validTarget(z)
    local t = z:getTarget()
    return t and instanceof(t, "IsoPlayer") and not t:isDead() and t:getCurrentSquare() and t or nil
end

-- 고정을 풀고 현재 애니메이션 상태에 맞는 바닐라 AI 상태로 되돌린다 (원본 PZM_ActionStateAdapter 방식).
--   walktoward : 대상이 있으면 그쪽 경로 + WalkToward, 없으면 Idle
--   idle       : 대상이 있으면 경로 + WalkToward (고정 중 애니메이션이 idle 로 떨어졌을 수 있다)
--   attack     : 대상이 공격 거리 밖이면(bAttack=false) 공격을 끝낸 것으로 하고(ZombieBiteDone,
--                actiongroups zombie/attack/to_idle.xml) 경로 + WalkToward. [원본과 다름]
--                돌진 중 플레이어 곁을 지나면 애니메이션이 lunge->attack 으로 넘어가고(bAttack,
--                lunge/to_attack.xml) 돌진 클립이 바닐라 공격 클립을 덮어 ZombieBiteDone 이 안 서서
--                attack 에 남는다. 원본처럼 AttackState 로 돌리면 멀리 있는 대상을 향해 헛공격 모션을 한다.
--                대상이 공격 거리 안이면 원본대로 AttackState (물기).
--   face-target: 원본대로 ZombieFaceTargetState 로 돌린 뒤, 대상을 보고 idle 로 넘어가면 바로 다시 쫓는다.
--                [원본과 다름] 바닐라는 face-target -> idle(face-target/to_idle.xml, isFacingTarget) 때 AI 가
--                ZombieIdleState 로 강제 전환돼(StateMachineComponent) 3~4초 멈춘다.
--   그 외      : 애니메이션 상태 이름으로 등록된 AI 상태 (attack, lunge, climbfence 등)
--   등록 없음  : 대상 있으면 WalkToward, 없으면 Idle
local function resumeVanilla(z)
    local raw = z:getCurrentActionContextStateName()
    local name = S.normState(raw)
    local resume = raw and z:tryGetAIState(raw) or nil
    local t = validTarget(z)
    local how
    if name == "walktoward" then
        if t and resume then
            z:pathToCharacter(t)
            z:changeState(resume)
            how = "walktoward"
        else
            z:changeState(ZombieIdleState.instance())
            how = "idle"
        end
    elseif name == "idle" and t then
        z:pathToCharacter(t)
        z:changeState(WalkTowardState.instance())
        how = "walktoward(from idle)"
    elseif name == "attack" and t and not z:getVariableBoolean("bAttack") then
        -- ZombieBiteDone 으로 애니가 attack->idle 로 넘어가면 AI 가 ZombieIdleState 로 강제 전환된다
        -- (StateMachineComponent.actionStateChanged). ZombieIdleState 는 대상을 쫓지 않아 수 초간 멀뚱히 선다.
        -- 그래서 idle 로 넘어간 뒤 OnTick 에서 한 번 더 경로 + WalkToward 를 건다(_pendingChase).
        z:setVariable("ZombieBiteDone", true)
        z:pathToCharacter(t)
        z:changeState(WalkTowardState.instance())
        _pendingChase[z] = { t = getTimestampMs(), from = "attack" }
        how = "walktoward(attack out of reach)"
    elseif name == "face-target" and t and resume then
        z:changeState(resume)
        _pendingChase[z] = { t = getTimestampMs(), from = "face-target" }
        how = "face-target(chase on idle)"
    elseif resume then
        z:changeState(resume)
        how = tostring(raw)
    elseif t then
        z:pathToCharacter(t)
        z:changeState(WalkTowardState.instance())
        how = "walktoward(fallback)"
    else
        z:changeState(ZombieIdleState.instance())
        how = "idle(fallback)"
    end
    return raw, how
end

-- 밴시 포효(client/features/banshee.lua)가 같은 고정·해제를 쓴다.
--   holdAI(z): 경로를 끊고 바닐라 무동작 상태(S.HOLD_STATE)로 바꾼다. 상태를 못 얻으면 false.
--   resumeVanilla(z): 위 resumeVanilla 그대로 (해제 후 다시 쫓기 _pendingChase 는 아래 OnTick 이 처리).
function S.holdAI(z)
    local hs = z:tryGetAIState(S.HOLD_STATE)
    if not hs then return false end
    if z:getCurrentState() ~= hs then
        local pfb = z:getPathFindBehavior2()
        if pfb then pfb:cancel() end
        z:setPath2(nil)
        z:changeState(hs)
    end
    return true
end
S.resumeVanilla = resumeVanilla

local function release(e, why)
    if not e.held then return end
    e.held = false
    local z = e.z
    if not z or z:isDead() or z:isOnFloor() or z:isKnockedDown() then return end
    local raw, how = resumeVanilla(z)
    print(LOG .. "release zid=" .. tostring(e.zid) .. " why=" .. tostring(why)
        .. " anim=" .. tostring(raw) .. " resume=" .. tostring(how))
end

local function clearAnim(z)
    if z then
        z:setVariable(S.VAR_PHASE, "")
        z:clearVariable(S.VAR_PROGRESS)
    end
end

local function faceDir(z, dx, dy)
    if not dx or not dy then return end
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.001 then return end
    z:setTargetAndCurrentDirection(dx / len, dy / len)
end

-- 예고 중 바라볼 대상: 서버가 고른 대상(tid), 없으면 이 클라 좀비의 대상
local function warnTarget(e)
    local t = nil
    if e.tid and e.tid >= 0 and getPlayerByOnlineID then
        t = getPlayerByOnlineID(e.tid)
    end
    if not t then t = validTarget(e.z) end
    if t and not t:isDead() and t:getCurrentSquare() then return t end
    return nil
end

-- ── 예고음 (원본 PZM_applyPhaseVocal / PZM_suppressVanillaVocal / PZM_stopCustomVocal) ──
local function muteVanillaVocal(z)
    pcall(function()
        local h = z.vocalEvent
        if h ~= nil and h ~= 0 then
            z:getEmitter():stopSoundLocal(h)
            z.vocalEvent = 0
        end
    end)
end

local function stopVocal(e)
    local h = e.vocal
    e.vocal = nil
    e.muteVanilla = false
    if h ~= nil and h ~= 0 and e.z then
        local ok, err = pcall(function() e.z:getEmitter():stopSoundLocal(h) end)
        if not ok then print(LOG .. "warn vocal stop failed zid=" .. tostring(e.zid) .. " err=" .. tostring(err)) end
    end
end

local function startWarnVocal(e)
    stopVocal(e)
    local z = e.z
    e.muteVanilla = true
    muteVanillaVocal(z)
    local ok, h = pcall(function() return z:getEmitter():playVocals(S.WARN_SOUND) end)
    if ok and h ~= nil and h ~= 0 then
        e.vocal = h
    else
        e.muteVanilla = false
        print(LOG .. "warn vocal failed zid=" .. tostring(e.zid) .. " ok=" .. tostring(ok) .. " ret=" .. tostring(h))
    end
end

local function finish(k, e, reason)
    stopVocal(e)
    release(e, "end")
    clearAnim(e.z)
    _act[k] = nil
    if e.z and isOwner(e.z) then
        _watch[k] = { z = e.z, zid = e.zid, untilMs = getTimestampMs() + WATCH_MS, lastLog = 0 }
    end
    print(LOG .. "end zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq) .. " reason=" .. tostring(reason))
end

-- ── 피격 (모든 클라, 자기 로컬 플레이어) ──────────────────────────────────────
-- 넘어짐 클립 선택 변수: 켜면 PongDuSlammerFall 노드가 바닐라 밀려 넘어짐을 덮는다.
-- bumped 상태를 벗어나면 OnTick 이 지운다.
local function markFall(player)
    player:setVariable(S.VAR_PLAYER_FALL, true)
    _fallVar[player] = getTimestampMs()
end

local function bumpFall(player, z)
    if player:isBumped() or player:isOnFloor() then return end
    -- 울타리 넘기 실패 클립은 앞으로 몸을 던지며 구른다. 돌진 방향(슬래머가 보는 쪽)으로
    -- 몸을 돌려 놓아야 밀린 방향으로 날아간다. BumpedState.enter 가 애니 각도를 방향으로 쓰므로
    -- 애니 각도까지 같이 돌린다(setTargetAndCurrentDirection).
    local f = z:getForwardDirection()
    if f and (f:getX() ~= 0 or f:getY() ~= 0) then
        player:setTargetAndCurrentDirection(f:getX(), f:getY())
    end
    markFall(player)
    player:clearVariable("BumpFallType")
    player:setBumpType("stagger")
    player:setBumpDone(false)
    player:setBumpFall(true)
    player:setBumpedChr(z)
    if z:isBehind(player) then
        player:setBumpFallType("pushedBehind")
    else
        player:setBumpFallType("pushedFront")
    end
    player:reportEvent("wasBumped")
end

-- 슬래머 몸에 부딪힌 자기 로컬 플레이어 (원본 PZM_onCharacterCollide)
local function onCollide(first, second)
    local p, z
    if instanceof(first, "IsoPlayer") and instanceof(second, "IsoZombie") then
        p, z = first, second
    elseif instanceof(second, "IsoPlayer") and instanceof(first, "IsoZombie") then
        p, z = second, first
    else
        return
    end
    local e = _act[keyOf(z:getOnlineID(), z)]
    if not e or e.ph ~= PH.SPRINT or e.z ~= z then return end
    if not p:isLocalPlayer() or p:isDead() or p:getVehicle() then return end
    if e.hitLocal[p] then return end
    if not p:getCurrentSquare() then return end
    e.hitLocal[p] = true
    bumpFall(p, z)
    print(LOG .. "hit local player=" .. tostring(p:getUsername()) .. " zid=" .. tostring(e.zid)
        .. " seq=" .. tostring(e.seq))
    S.sendClaim(p, "Hit", { ["zid"] = e.zid, ["seq"] = e.seq }, z)
end

-- ── 충돌 (소유 클라) ─────────────────────────────────────────────────────────
-- 부딪힌 면: 충돌 플래그 중 돌진(앞) 방향과 가장 맞는 것 (원본 PZM_getImpactDirection)
local function impactDir(z, e)
    local fx, fy = e.dx or 0, e.dy or 0
    if fx == 0 and fy == 0 then
        local f = z:getForwardDirection()
        fx, fy = f:getX(), f:getY()
    end
    local best, bestScore = nil, -999
    local c = {
        { z:isCollidedN(), "N", -fy },
        { z:isCollidedS(), "S", fy },
        { z:isCollidedE(), "E", fx },
        { z:isCollidedW(), "W", -fx },
    }
    for _, v in ipairs(c) do
        if v[1] and v[3] > bestScore then best, bestScore = v[2], v[3] end
    end
    return best
end

-- 충돌 플래그가 하나도 없을 때(모서리 등): 돌진 방향의 주축으로 면을 고른다
local function chargeAxisDir(z, e)
    local fx, fy = e.dx or 0, e.dy or 0
    if fx == 0 and fy == 0 then
        local f = z:getForwardDirection()
        fx, fy = f:getX(), f:getY()
    end
    if math.abs(fx) >= math.abs(fy) then
        return fx >= 0 and "E" or "W"
    end
    return fy >= 0 and "S" or "N"
end

-- 차량 충돌: isCollidedWithVehicle 은 어느 차인지 안 알려준다(IsoMovingObject.java:918).
-- 같은 층 S.VEHICLE_FIND_RANGE 칸 안의 가장 가까운 차를 부딪힌 차로 본다.
-- (IsoCell:getVehicles 는 Set 이라 Lua 에서 인덱스로 못 돈다 -> 주변 칸의 getVehicleContainer 를 본다)
local function collidedVehicle(z)
    local cell = getCell()
    local cx, cy, fz = math.floor(z:getX()), math.floor(z:getY()), math.floor(z:getZ())
    local r = S.VEHICLE_FIND_RANGE
    local best, bestD = nil, r + 1
    for dy = -r, r do
        for dx = -r, r do
            local sq = cell:getGridSquare(cx + dx, cy + dy, fz)
            local v = sq and sq:getVehicleContainer()
            if v and v ~= best then
                local d = z:DistTo(v)
                if d < bestD then best, bestD = v, d end
            end
        end
    end
    return best, bestD
end

local function checkCrash(e, tnow)
    if e.crashSent or tnow - e.t0 < CRASH_GRACE_MS then return end
    local z = e.z
    local hitVehicle = z:isCollidedWithVehicle()
    if not (z:isCollidedThisFrame() or hitVehicle) then return end
    e.crashSent = true
    local sq = z:getCurrentSquare()
    local dir = impactDir(z, e)
    local vid = -1
    if hitVehicle then
        local v, d = collidedVehicle(z)
        if v then
            vid = v:getId()
            print(LOG .. "crash vehicle found zid=" .. tostring(e.zid) .. " vid=" .. tostring(vid)
                .. " script=" .. tostring(v:getScriptName()) .. " dist=" .. string.format("%.2f", d))
        else
            print(LOG .. "crash vehicle not found within " .. tostring(S.VEHICLE_FIND_RANGE) .. " zid=" .. tostring(e.zid))
        end
    elseif not dir then
        dir = chargeAxisDir(z, e)
        print(LOG .. "crash dir fallback to charge axis zid=" .. tostring(e.zid) .. " dir=" .. dir)
    end
    print(LOG .. "crash detected zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq)
        .. " vehicle=" .. tostring(hitVehicle) .. " vid=" .. tostring(vid) .. " dir=" .. tostring(dir)
        .. " state=" .. tostring(z:getCurrentActionContextStateName())
        .. " at " .. string.format("%.2f,%.2f", z:getX(), z:getY()))
    local reporter = getSpecificPlayer(0) or getPlayer()
    S.sendClaim(reporter, "Crash", {
        ["zid"] = e.zid, ["seq"] = e.seq,
        ["hx"] = sq and sq:getX() or math.floor(z:getX()),
        ["hy"] = sq and sq:getY() or math.floor(z:getY()),
        ["hz"] = sq and sq:getZ() or math.floor(z:getZ()),
        ["dir"] = dir or "",
        ["vid"] = vid,
    }, z)
end

-- 10칸 도달 (소유 클라): 서버에 알리고 바로 회복으로 넘어간다. 서버 recovery 통지가 오면 같은 단계라 그대로 잇는다.
local function checkArrive(e, tnow)
    if e.arriveSent or not e.sx then return end
    local z = e.z
    local dx, dy = z:getX() - e.sx, z:getY() - e.sy
    local d = math.sqrt(dx * dx + dy * dy)
    if d < S.CHARGE_DISTANCE then return end
    e.arriveSent = true
    print(LOG .. "arrive zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq)
        .. " d=" .. string.format("%.2f", d) .. " ms=" .. tostring(tnow - e.t0))
    e.ph = PH.RECOVERY
    e.t0 = tnow
    local f = z:getForwardDirection()
    e.fx, e.fy = f:getX(), f:getY()
    z:setVariable(S.VAR_PHASE, PH.RECOVERY)
    local reporter = getSpecificPlayer(0) or getPlayer()
    S.sendClaim(reporter, "Arrive", { ["zid"] = e.zid, ["seq"] = e.seq, ["d"] = string.format("%.1f", d) }, z)
end

-- 돌진 중 바닐라가 넘기(climbfence)를 걸었다 (소유 클라): 넘으려는 울타리 면을 충돌로 보고한다.
-- 면 방향: 돌진 방향과 가까운 순서로 4방향을 보며 그 쪽에 넘을 수 있는 오브젝트(getHoppableTo)가 있는 것.
local function climbCrash(e)
    if e.crashSent then return end
    e.crashSent = true
    local z = e.z
    local sq = z:getCurrentSquare()
    local fx, fy = e.fx or e.dx or 0, e.fy or e.dy or 0
    local order = {
        { "N", -fy, IsoDirections.N }, { "S", fy, IsoDirections.S },
        { "E", fx, IsoDirections.E },  { "W", -fx, IsoDirections.W },
    }
    table.sort(order, function(a, b) return a[2] > b[2] end)
    local dir = nil
    if sq then
        for _, o in ipairs(order) do
            local adj = sq:getAdjacentSquare(o[3])
            if adj and sq:getHoppableTo(adj) then dir = o[1]; break end
        end
    end
    if not dir then dir = impactDir(z, e) or order[1][1] end
    print(LOG .. "climb crash zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq) .. " dir=" .. tostring(dir)
        .. " at " .. string.format("%.2f,%.2f", z:getX(), z:getY()))
    local reporter = getSpecificPlayer(0) or getPlayer()
    S.sendClaim(reporter, "Crash", {
        ["zid"] = e.zid, ["seq"] = e.seq,
        ["hx"] = sq and sq:getX() or math.floor(z:getX()),
        ["hy"] = sq and sq:getY() or math.floor(z:getY()),
        ["hz"] = sq and sq:getZ() or math.floor(z:getZ()),
        ["dir"] = dir, ["climb"] = "1",
    }, z)
end

local function knockDownNow(z, zid)
    if not z:isOnFloor() and not z:isKnockedDown() then
        z:setIgnoreMovement(false)
        z:setFallOnFront(false)
        z:knockDown(false)
        print(LOG .. "crash knockdown zid=" .. tostring(zid))
    end
end

local function crashFall(e)
    local z = e.z
    release(e, "crash")
    -- 넘기(climbfence) 중이면 ClimbOverFenceState.execute 가 매 틱 setKnockedDown(false) 로 덮고,
    -- climbfence 애니에는 넘어짐 전이가 없다(staggerback 으로만 가서 일어남). 그래서 넘기를 끝내
    -- (ClimbFenceFinished -> climbfence/to_idle.xml) idle 로 돌린 뒤 다음 틱에 넘어뜨린다.
    -- idle 에서는 높은 담장 충돌과 같은 falldown(idle/to_falldown.xml)이 나온다.
    if S.normState(z:getCurrentActionContextStateName()) == "climbfence" then
        z:setVariable("ClimbFenceFinished", true)
        _pendingKnock[z] = { zid = e.zid, t = getTimestampMs() }
        print(LOG .. "crash knockdown deferred (climbfence) zid=" .. tostring(e.zid))
        return
    end
    -- 정면 충돌이므로 뒤로 넘어진다 (원본 PZM_onCrashRecoveryEnter)
    knockDownNow(z, e.zid)
end

-- ── 단계 수신 ────────────────────────────────────────────────────────────────
S.clientHandler = function(args, zobj)
    args = args or {}
    local zid = tonumber(args["zid"])
    local ph = args["ph"]
    local z = zobj or (zid and findZombie(zid))
    if not z then
        print(LOG .. "phase " .. tostring(ph) .. " for zid=" .. tostring(zid) .. " but zombie not on this client")
        return
    end
    local k = keyOf(zid, z)
    local e = _act[k]

    if ph == PH.NONE then
        if e then
            e.z = z
            finish(k, e, "server none")
        else
            clearAnim(z)
        end
        return
    end

    if not e then
        e = { hitLocal = {} }
        _act[k] = e
    end
    local newSeq = tonumber(args["seq"])
    local changed = e.ph ~= ph or e.seq ~= newSeq
    if changed then stopVocal(e) end
    e.z, e.zid, e.ph = z, zid, ph
    e.seq = newSeq
    e.dx, e.dy = tonumber(args["dx"]), tonumber(args["dy"])
    e.tid = tonumber(args["tid"])
    e.t0 = getTimestampMs()
    e.fx, e.fy = nil, nil

    _watch[k] = nil
    print(LOG .. "phase zid=" .. tostring(zid) .. " seq=" .. tostring(e.seq) .. " ph=" .. tostring(ph)
        .. " owner=" .. tostring(isOwner(z))
        .. " state=" .. tostring(z:getCurrentActionContextStateName())
        .. " ai=" .. tostring(z:getCurrentStateName()))

    if ph == PH.CRASH then
        clearAnim(z)
        if isOwner(z) then crashFall(e) end
        return
    end

    if ph == PH.WARN then
        if changed then startWarnVocal(e) end
        z:setVariable(S.VAR_PROGRESS, 0)
    end

    z:setVariable(S.VAR_PHASE, ph)
    if ph == PH.SPRINT then
        e.hitLocal = {}
        e.crashSent = false
        e.arriveSent = false
        e.sx, e.sy = z:getX(), z:getY()
        e.lx, e.ly, e.lastLog = z:getX(), z:getY(), e.t0
        -- 돌진 방향: 이 클라에서 본 대상 쪽으로 한 번 잡는다. 대상이 없으면 서버 방향 (원본 PZM_captureSprintFacing)
        if isOwner(z) then
            local t = validTarget(z)
            if t then
                e.fx, e.fy = t:getX() - z:getX(), t:getY() - z:getY()
            else
                e.fx, e.fy = e.dx, e.dy
            end
            faceDir(z, e.fx, e.fy)
        end
    elseif ph == PH.RECOVERY then
        local f = z:getForwardDirection()
        e.fx, e.fy = f:getX(), f:getY()   -- 들어올 때 방향 유지 (LOCK_ON_ENTER)
    end
end

-- 서버 MP 수신
Events.OnServerCommand.Add(function(module, command, args)
    if module ~= S.NET then return end
    if command == "Phase" then
        S.clientHandler(args, nil)
    elseif command == "ThumpBroken" then
        if S.clientThumpBroken then S.clientThumpBroken(args, nil) end
    elseif command == "Fall" then
        -- 다른 플레이어가 맞음: 이 클라에 보이는 그 플레이어도 같은 클립으로 넘어지게 변수를 켠다
        local pid = tonumber(args and args["pid"])
        local p = pid and getPlayerByOnlineID and getPlayerByOnlineID(pid)
        if p and not p:isLocalPlayer() then
            markFall(p)
            print(LOG .. "remote fall player=" .. tostring(p:getUsername()))
        end
    end
end)

-- ── 매 틱 ────────────────────────────────────────────────────────────────────
Events.OnTick.Add(function()
    local tnow = getTimestampMs()
    for k, e in pairs(_act) do
        local z = e.z
        if not z or z:isDead() then
            _act[k] = nil
        elseif tnow - e.t0 > SAFETY_MS then
            finish(k, e, "safety timeout ph=" .. tostring(e.ph))
        elseif e.ph ~= PH.CRASH then
            if e.muteVanilla then muteVanillaVocal(z) end
            local owner = isOwner(z)
            local policy = nil
            if owner then
                local state = S.normState(z:getCurrentActionContextStateName())
                local table_ = S.HOLD_STATES[e.ph]
                policy = table_ and table_[state or ""] or nil
                if policy ~= e.policy then
                    print(LOG .. "policy zid=" .. tostring(e.zid) .. " ph=" .. tostring(e.ph)
                        .. " state=" .. tostring(state) .. " -> " .. tostring(policy or "yield"))
                    e.policy = policy
                end
                if policy == "hold" then
                    hold(e)
                    if e.ph == PH.WARN then
                        local t = warnTarget(e)
                        if t then faceDir(z, t:getX() - z:getX(), t:getY() - z:getY()) end
                    elseif e.ph == PH.RECOVERY then
                        faceDir(z, e.fx, e.fy)
                    end
                elseif policy == "crash" then
                    -- 넘기를 막지 않고(손을 떼고) 울타리 충돌로 보고한다. 서버가 crash 를 보내면 넘기를 끝내고
                    -- 넘어진다(crashFall).
                    if e.ph == PH.SPRINT then climbCrash(e) end
                    release(e, "climb crash")
                elseif policy == "suppress" then
                    -- 돌진 중 몸 충돌로 bumped 에 들어감: 바닐라 상태로 돌려 놓고 bumped 를 바로 끝낸다
                    release(e, "bumped")
                    z:setBumpDone(true)
                    z:reportEvent("ActiveAnimFinishing")
                else
                    release(e, "yield " .. tostring(state))
                end
            elseif e.held then
                e.held = false   -- 소유권이 넘어가면 새 소유 클라가 고정한다
            end
            -- 돌진 방향은 고정 여부와 상관없이 다시 건다 (원본도 sprint 방향은 항상 재적용)
            if owner and e.ph == PH.SPRINT then faceDir(z, e.fx, e.fy) end
            if e.ph == PH.WARN then
                local pr = (tnow - e.t0) / S.WARN_MS
                if pr > 1 then pr = 1 elseif pr < 0 then pr = 0 end
                z:setVariable(S.VAR_PROGRESS, pr * S.WARN_CLIP_END)   -- 퓨커 클립의 젖히기 구간만
            end
            -- 단계 변수는 다른 코드나 좀비 재로드로 지워질 수 있어 계속 세운다
            if z:getVariableString(S.VAR_PHASE) ~= e.ph then
                z:setVariable(S.VAR_PHASE, e.ph)
            end
            if e.ph == PH.SPRINT then
                if owner and policy == "hold" then checkCrash(e, tnow) end
                if owner and not e.crashSent then checkArrive(e, tnow) end
                if owner and tnow - e.lastLog >= SPRINT_LOG_MS then
                    local dx, dy = z:getX() - e.lx, z:getY() - e.ly
                    local tx, ty = z:getX() - (e.sx or e.lx), z:getY() - (e.sy or e.ly)
                    print(LOG .. "sprint progress zid=" .. tostring(e.zid)
                        .. " moved=" .. string.format("%.2f", math.sqrt(dx * dx + dy * dy))
                        .. " total=" .. string.format("%.2f", math.sqrt(tx * tx + ty * ty))
                        .. " state=" .. tostring(z:getCurrentActionContextStateName())
                        .. " ai=" .. tostring(z:getCurrentStateName()))
                    e.lx, e.ly, e.lastLog = z:getX(), z:getY(), tnow
                end
            end
        end
    end

    -- 넘기를 끝낸 슬래머 넘어뜨리기 (crashFall 참고)
    for z, p in pairs(_pendingKnock) do
        local st = z and not z:isDead() and S.normState(z:getCurrentActionContextStateName())
        if not st then
            _pendingKnock[z] = nil
        elseif st ~= "climbfence" then
            _pendingKnock[z] = nil
            knockDownNow(z, p.zid)
        elseif tnow - p.t > KNOCK_WAIT_MS then
            _pendingKnock[z] = nil
            print(LOG .. "crash knockdown failed: still climbfence zid=" .. tostring(p.zid))
        end
    end

    -- 해제(attack 종료 / face-target) 뒤 idle 로 떨어진 슬래머 다시 쫓기 (resumeVanilla 참고)
    for z, pc in pairs(_pendingChase) do
        if not z or z:isDead() or tnow - pc.t > CHASE_WAIT_MS then
            if z and not z:isDead() then
                print(LOG .. "chase wait expired zid=" .. tostring(z:getOnlineID()) .. " from=" .. tostring(pc.from)
                    .. " anim=" .. tostring(z:getCurrentActionContextStateName()))
            end
            _pendingChase[z] = nil
        elseif S.normState(z:getCurrentActionContextStateName()) == "idle" then
            _pendingChase[z] = nil
            local t = validTarget(z)
            if t then
                z:pathToCharacter(t)
                z:changeState(WalkTowardState.instance())
                print(LOG .. "chase resumed zid=" .. tostring(z:getOnlineID()) .. " after " .. tostring(pc.from) .. " end")
            end
        end
    end

    -- 넘어짐 변수 정리: bumped 를 벗어났으면(일어나기 시작) 끈다
    for p, t0 in pairs(_fallVar) do
        local age = tnow - t0
        local st = p and S.normState(p:getCurrentActionContextStateName())
        if not p or age > FALL_VAR_MAX_MS or (age > FALL_VAR_MIN_MS and st ~= "bumped") then
            if p then
                p:clearVariable(S.VAR_PLAYER_FALL)
                print(LOG .. "fall var cleared player=" .. tostring(p:getUsername()) .. " state=" .. tostring(st)
                    .. " age=" .. tostring(age))
            end
            _fallVar[p] = nil
        end
    end

    -- 돌진이 끝난 뒤 감시 (소유 클라): 애니메이션은 climbfence/climbwindow 인데 AI 가 짝이 아니면
    -- 그 자세로 굳으므로 짝 상태로 맞춘다. 그 밖엔 상태만 기록한다(멀뚱히 서 있는 원인 추적용).
    for k, w in pairs(_watch) do
        local z = w.z
        if not z or z:isDead() or tnow > w.untilMs or not isOwner(z) then
            _watch[k] = nil
        else
            local raw = z:getCurrentActionContextStateName()
            local name = S.normState(raw)
            if RESYNC_STATES[name or ""] then
                local want = z:tryGetAIState(raw)
                if want and z:getCurrentState() ~= want then
                    print(LOG .. "resync zid=" .. tostring(w.zid) .. " anim=" .. tostring(raw)
                        .. " ai=" .. tostring(z:getCurrentStateName()) .. " -> " .. tostring(raw))
                    z:changeState(want)
                end
            end
            if tnow - w.lastLog >= WATCH_LOG_MS then
                w.lastLog = tnow
                local t = z:getTarget()
                print(LOG .. "after zid=" .. tostring(w.zid) .. " anim=" .. tostring(raw)
                    .. " ai=" .. tostring(z:getCurrentStateName())
                    .. " target=" .. tostring(t and instanceof(t, "IsoPlayer") and t:getUsername() or t)
                    .. " moving=" .. tostring(z:isMoving())
                    .. " at " .. string.format("%.2f,%.2f", z:getX(), z:getY()))
            end
        end
    end
end)

-- ── 낮은 울타리·막힘 해머링 (소유 클라, 돌진 단계가 아닐 때) ─────────────────────────
-- 사용자 지시: 길을 막는 낮은 울타리는 넘지 말고 해머링(thump)으로 부순다. 대상이 있는데 막혀 멈춰 있어도 같다.
--   바닐라: 걷는 좀비는 낮은 울타리에 부딪히면 넘는다(IsoMovingObject.checkHitHoppable).
--     맵 울타리(IsoObject)의 getThumpableFor 는 걷는 좀비에게 nil 이라(기는 좀비만, IsoObject.java:6051)
--     thump 대상으로 세워도 ThumpState.isThumpTargetValid 에서 바로 빠진다.
--   그래서 부딪히기 전에(LOOK_DIST 안) 이 클라의 울타리 사본에 setMovedThumpable(true) 를 켜서
--   getThumpableFor 가 자기 자신을 주게 하고 setThumpTarget 한다. bthump 가 참이 되어 thump 상태로 가고
--   해머링 클립이 돈다. 즉시 파괴(확정)는 소유 클라 ThumpHit 보고를 받은 서버(server/PongDuSlammerServer.lua)가 하고,
--   서버 topTarget 은 BrokenFences/BentFences 울타리를 getThumpableFor 와 무관하게 고르므로 서버 쪽 변경은 없다.
--   대상: BrokenFences·BentFences 에 등록된 맵 울타리만. 그 밖의 낮은 담(벽돌 등)은 바닐라대로 넘는다.
--     플레이어가 지은 낮은 울타리(IsoThumpable)는 getThumpableFor 가 걷는 좀비에게 무조건 nil 이고
--     movedThumpable 도 안 봐서(IsoThumpable.java:1138) thump 상태를 유지할 수 없어 바닐라대로 넘는다.
--   막힘: 대상이 있는데 STUCK_MS 동안 STUCK_DIST 도 못 움직이면 대상 쪽 면의 문·창문(바리케이드 포함)·
--     위 울타리를 친다. 건축물(IsoThumpable)은 샌드박스 ThumpOnConstruction 을 따른다(바닐라와 같음).
--   켠 movedThumpable 은 슬래머가 thump 를 그만두면(UNFLAG_MS 뒤) 끈다. 켜져 있는 동안은 이 클라의
--   다른 좀비도 그 울타리를 넘지 않고 친다.
local LOOK_DIST   = 0.6    -- 면까지 이 거리 안이면 부딪히기 전에 thump 를 건다 (칸)
local LOOK_DOT    = 0.7    -- 진행 방향과 면 방향의 최소 내적
local STUCK_MS    = 1500
local STUCK_DIST  = 0.15
local STUCK_MIN_TARGET = 1.2   -- 대상이 이보다 가까우면 공격 거리라 막힘으로 보지 않는다
local UNFLAG_MS   = 1000
local MOVE_STATES = { walktoward = true, pathfind = true, lunge = true }
local STUCK_STATES = { walktoward = true, pathfind = true, lunge = true, idle = true }
local FACES = {
    { name = "N", dx = 0,  dy = -1 }, { name = "S", dx = 0, dy = 1 },
    { name = "E", dx = 1,  dy = 0 },  { name = "W", dx = -1, dy = 0 },
}
local _flag  = {}   -- [IsoObject] = { z, zid, t }  이 클라가 movedThumpable 을 켠 울타리
local _stuck = {}   -- [IsoZombie] = { x, y, t }
local _thumpClock = {}  -- [IsoZombie] = { t0, nextMs, n }  소유 클라 해머링 타격 시계
local _tail  = {}   -- [IsoZombie] = { zid, t0, untilMs, held, fx, fy }  꼬리 클립 재생 중

local function spriteName(o)
    local spr = o and o:getSprite()
    return spr and spr:getName() or tostring(o)
end

local function lowFence(sq, op)
    local h = sq:getHoppableTo(op)
    if not h or instanceof(h, "IsoWindowFrame") or instanceof(h, "IsoThumpable") then return nil end
    if BrokenFences.getInstance():isBreakableObject(h) then return h end
    local bf = BentFences.getInstance()
    if bf:isUnbentObject(h) or bf:isBentObject(h) then return h end
    return nil
end

-- 면(sq -> op) 의 thump 대상. withVanilla 면 문·창문도 본다. 반환: 대상, 종류
local function faceTarget(z, sq, op, withVanilla)
    if withVanilla then
        local d = sq:getDoorTo(op) or sq:getWindowTo(op) or sq:getWindowThumpableTo(op)
        if d then
            local t = d:getThumpableFor(z)
            if t and not (instanceof(t, "IsoThumpable") and not SandboxVars.ZombieLore.ThumpOnConstruction) then
                return t, "vanilla"
            end
        end
    end
    local f = lowFence(sq, op)
    if f then return f, "fence" end
    return nil
end

local function startThump(z, t, kind, why, face, tnow)
    if kind == "fence" and not t:isMovedThumpable() then
        t:setMovedThumpable(true)
        _flag[t] = { z = z, zid = z:getOnlineID(), t = tnow }
    end
    if not t:getThumpableFor(z) then
        print(LOG .. "block thump skipped zid=" .. tostring(z:getOnlineID()) .. " obj=" .. spriteName(t)
            .. " reason=" .. why .. " (no thumpable)")
        return false
    end
    z:setThumpTarget(t)
    z:setPath2(nil)
    print(LOG .. "block thump start zid=" .. tostring(z:getOnlineID()) .. " obj=" .. spriteName(t)
        .. " kind=" .. kind .. " reason=" .. why .. " face=" .. face
        .. string.format(" at %.2f,%.2f", z:getX(), z:getY()))
    return true
end

-- ── 해머링 타격 보고·꼬리 클립 ───────────────────────────────────────────────────
-- 타격 보고 (소유 클라): thump 상태에 들어간 순간 해머링 노드(PongDuSlammer_Thump.xml)가 클립을 0프레임부터 튼다.
--   그 시각 + S.THUMP_HIT_MS 에 첫 ThumpHit, 그 뒤 S.THUMP_PERIOD_MS 마다 보낸다. 서버가 받는 즉시 부순다.
--   ThumpFrame 이벤트는 Lua 로 받을 수 없어(ThumpState 안에서만 센다) 같은 시각을 이 클라 시계로 잰다.
--   돌진 단계 중 thump(Sprint/Recovery 노드가 덮음)는 해머링이 아니므로 보내지 않는다.
-- 꼬리 클립 (모든 클라): 서버 ThumpBroken 을 받으면 S.VAR_THUMP_TAIL 을 S.THUMP_TAIL_MS 동안 세운다.
--   노드는 thump 를 떠난 뒤 갈 수 있는 상태 폴더(idle·walktoward·pathfind·lunge·face-target·attack 와 -network)에 있다.
--   클립은 ZAttack 프레임 41(타격)~72 라 해머링이 끊긴 자리에서 이어진다.
--   소유 클라는 그동안 제자리 고정(S.HOLD_STATE, 경로 취소, 방향 유지)하고 끝나면 resumeVanilla 로 다시 쫓는다.
--   맞아서 비틀거림·넘어짐 등 다른 상태로 가면 꼬리를 바로 끝낸다.
local TAIL_STATES = { idle = true, walktoward = true, pathfind = true, lunge = true, ["face-target"] = true,
                      attack = true, thump = true }

local function thumpClockStop(z, why)
    local c = _thumpClock[z]
    if not c then return end
    _thumpClock[z] = nil
    print(LOG .. "thump clock end zid=" .. tostring(z:getOnlineID()) .. " hits=" .. tostring(c.n)
        .. " ms=" .. tostring(getTimestampMs() - c.t0) .. " why=" .. tostring(why))
end

local function thumpClockTick(z, tnow, charging)
    if charging then thumpClockStop(z, "charging") return end
    local c = _thumpClock[z]
    if not c then
        c = { t0 = tnow, nextMs = tnow + S.THUMP_HIT_MS, n = 0 }
        _thumpClock[z] = c
        local tt = z:getThumpTarget()
        print(LOG .. "thump clock start zid=" .. tostring(z:getOnlineID()) .. " target=" .. tostring(tt and spriteName(tt))
            .. string.format(" at %.2f,%.2f", z:getX(), z:getY()))
        return
    end
    if tnow < c.nextMs then return end
    c.n = c.n + 1
    local late = tnow - c.nextMs
    c.nextMs = c.nextMs + S.THUMP_PERIOD_MS
    if c.nextMs <= tnow then c.nextMs = tnow + S.THUMP_PERIOD_MS end   -- 긴 멈춤 뒤 몰아 보내지 않는다
    print(LOG .. "thump hit zid=" .. tostring(z:getOnlineID()) .. " n=" .. c.n .. " at=" .. tostring(tnow - c.t0)
        .. "ms late=" .. tostring(late) .. "ms")
    local reporter = getSpecificPlayer(0) or getPlayer()
    S.sendClaim(reporter, "ThumpHit", { ["zid"] = z:getOnlineID(), ["n"] = c.n }, z)
end

local function endTail(z, tl, why)
    _tail[z] = nil
    z:setVariable(S.VAR_THUMP_TAIL, false)
    local how = "-"
    if tl.held and isOwner(z) and not z:isDead() and not z:isOnFloor() and not z:isKnockedDown() then
        local raw
        raw, how = resumeVanilla(z)
        how = tostring(raw) .. " -> " .. tostring(how)
    end
    print(LOG .. "thump tail end zid=" .. tostring(tl.zid) .. " why=" .. tostring(why)
        .. " ms=" .. tostring(getTimestampMs() - tl.t0) .. " resume=" .. tostring(how))
end

S.clientThumpBroken = function(args, zobj)
    args = args or {}
    local zid = tonumber(args["zid"])
    local z = zobj or (zid and findZombie(zid))
    if not z or z:isDead() then
        print(LOG .. "thump broken for zid=" .. tostring(zid) .. " but zombie not on this client")
        return
    end
    local tnow = getTimestampMs()
    local f = z:getForwardDirection()
    _tail[z] = { zid = zid or z:getOnlineID(), t0 = tnow, untilMs = tnow + S.THUMP_TAIL_MS,
                 held = false, fx = f:getX(), fy = f:getY() }
    z:setVariable(S.VAR_THUMP_TAIL, true)
    thumpClockStop(z, "broken")
    print(LOG .. "thump tail start zid=" .. tostring(zid) .. " owner=" .. tostring(isOwner(z))
        .. " state=" .. tostring(z:getCurrentActionContextStateName()) .. " ai=" .. tostring(z:getCurrentStateName()))
end

local function tailTick()
    local tnow = getTimestampMs()
    for z, tl in pairs(_tail) do
        if not z or z:isDead() then
            _tail[z] = nil
        elseif tnow >= tl.untilMs then
            endTail(z, tl, "done")
        else
            local state = S.normState(z:getCurrentActionContextStateName())
            if not TAIL_STATES[state or ""] or z:isOnFloor() or z:isKnockedDown() then
                tl.held = false   -- 넘어짐·비틀거림은 바닐라에 맡긴다
                endTail(z, tl, "interrupted state=" .. tostring(state))
            else
                if not z:getVariableBoolean(S.VAR_THUMP_TAIL) then z:setVariable(S.VAR_THUMP_TAIL, true) end
                if isOwner(z) then
                    local hs = z:tryGetAIState(S.HOLD_STATE)
                    if hs then
                        if not tl.held then
                            local pfb = z:getPathFindBehavior2()
                            if pfb then pfb:cancel() end
                            z:setPath2(nil)
                            tl.held = true
                        end
                        if z:getCurrentState() ~= hs then z:changeState(hs) end
                        faceDir(z, tl.fx, tl.fy)
                    end
                elseif tl.held then
                    tl.held = false   -- 소유권이 넘어감
                end
            end
        end
    end
end

Events.OnTick.Add(tailTick)

-- 기합 (모든 클라): 해머링 클립은 thump 진입 순간 0프레임부터 돌므로, 같은 시계로 내려칠 때마다 기합을 낸다.
--   첫 기합 = 진입 + S.THUMP_HIT_MS - S.THUMP_SHOUT_LEAD_MS (소리 최대가 주먹이 닿는 순간), 이후 S.THUMP_PERIOD_MS 마다.
--   비소유 클라도 자기 화면의 thump 상태(소유 클라 상태를 따라감)에서 클립이 시작되므로 자기 시계로 맞춘다.
--   돌진 단계 중 thump 는 해머링이 아니므로 내지 않는다. 바닐라 좀비 울음은 그 순간 끈다(warn 예고음과 같은 방식).
local _shout = {}   -- [IsoZombie] = { t0, nextMs, n }

function S.clientThumpShoutUpdate(z)
    if z:isDead() then _shout[z] = nil return end
    local tnow = getTimestampMs()
    local state = S.normState(z:getCurrentActionContextStateName())
    local ph = z:getVariableString(S.VAR_PHASE)
    local charging = ph ~= nil and ph ~= "" and ph ~= PH.NONE
    if state ~= "thump" or charging then _shout[z] = nil return end
    local s = _shout[z]
    if not s then
        _shout[z] = { t0 = tnow, nextMs = tnow + S.THUMP_HIT_MS - S.THUMP_SHOUT_LEAD_MS, n = 0 }
        return
    end
    if tnow < s.nextMs then return end
    s.n = s.n + 1
    s.nextMs = s.nextMs + S.THUMP_PERIOD_MS
    if s.nextMs <= tnow then s.nextMs = tnow + S.THUMP_PERIOD_MS end
    muteVanillaVocal(z)
    local ok, h = pcall(function() return z:getEmitter():playVocals(S.THUMP_SHOUT_SOUND) end)
    print(LOG .. "thump shout zid=" .. tostring(z:getOnlineID()) .. " n=" .. s.n .. " at=" .. tostring(tnow - s.t0)
        .. "ms owner=" .. tostring(isOwner(z)) .. " ok=" .. tostring(ok) .. " h=" .. tostring(h))
end

local function unflagFor(z, tnow, force)
    for o, f in pairs(_flag) do
        if f.z == z and (force or tnow - f.t >= UNFLAG_MS) then
            if o:getObjectIndex() ~= -1 then o:setMovedThumpable(false) end
            _flag[o] = nil
            print(LOG .. "block thump unflag zid=" .. tostring(f.zid) .. " obj=" .. spriteName(o)
                .. " present=" .. tostring(o:getObjectIndex() ~= -1))
        end
    end
end

-- client/features/mutantspawn.lua 의 슬래머 OnZombieUpdate 가 매 프레임 부른다.
function S.clientBlockThumpUpdate(z)
    if not isOwner(z) or z:isDead() or z:isCrawling() then return end
    local tnow = getTimestampMs()
    if _tail[z] then _stuck[z] = nil return end   -- 꼬리 클립 중: 제자리 고정 (tailTick)
    local state = S.stateOf(z)
    local ph = z:getVariableString(S.VAR_PHASE)
    local charging = ph ~= nil and ph ~= "" and ph ~= PH.NONE
    if state == "thump" then
        for _, f in pairs(_flag) do if f.z == z then f.t = tnow end end
        _stuck[z] = nil
        thumpClockTick(z, tnow, charging)
        return
    end
    thumpClockStop(z, "state " .. tostring(state))
    unflagFor(z, tnow, false)
    if charging then _stuck[z] = nil return end
    if z:getThumpTarget() ~= nil or z:getThumpTimer() > 0 then return end
    local sq = z:getCurrentSquare()
    if not sq then return end
    local target = z:getTarget()
    if not target and not z:isRespondingToPlayerSound() then _stuck[z] = nil return end
    local cell = getCell()
    local x, y = z:getX(), z:getY()

    -- 1) 진행 방향 앞 낮은 울타리 (부딪혀 넘기 전에)
    if MOVE_STATES[state or ""] then
        local fwd = z:getForwardDirection()
        local fx, fy = fwd:getX(), fwd:getY()
        local sx, sy = sq:getX(), sq:getY()
        for _, fc in ipairs(FACES) do
            if fx * fc.dx + fy * fc.dy >= LOOK_DOT then
                local dist
                if fc.name == "N" then dist = y - sy
                elseif fc.name == "S" then dist = sy + 1 - y
                elseif fc.name == "W" then dist = x - sx
                else dist = sx + 1 - x end
                if dist <= LOOK_DIST then
                    local op = cell:getGridSquare(sx + fc.dx, sy + fc.dy, sq:getZ())
                    if op then
                        local t, kind = faceTarget(z, sq, op, false)
                        if t then startThump(z, t, kind, "ahead", fc.name, tnow) return end
                    end
                end
            end
        end
    end

    -- 2) 대상이 있는데 막혀 못 움직임
    if not target or not STUCK_STATES[state or ""] then _stuck[z] = nil return end
    local tdx, tdy = target:getX() - x, target:getY() - y
    if tdx * tdx + tdy * tdy < STUCK_MIN_TARGET * STUCK_MIN_TARGET then _stuck[z] = nil return end
    local st = _stuck[z]
    if not st then _stuck[z] = { x = x, y = y, t = tnow } return end
    local mdx, mdy = x - st.x, y - st.y
    if mdx * mdx + mdy * mdy > STUCK_DIST * STUCK_DIST then st.x, st.y, st.t = x, y, tnow return end
    if tnow - st.t < STUCK_MS then return end
    st.t = tnow   -- 못 찾아도 STUCK_MS 마다 한 번만 다시 본다
    local best, bestDot = nil, -2
    local tl = math.sqrt(tdx * tdx + tdy * tdy)
    for _, fc in ipairs(FACES) do
        local d = (tdx * fc.dx + tdy * fc.dy) / tl
        if d > 0.3 then
            local op = cell:getGridSquare(sq:getX() + fc.dx, sq:getY() + fc.dy, sq:getZ())
            if op then
                local t, kind = faceTarget(z, sq, op, true)
                if t and d > bestDot then best, bestDot = { t = t, kind = kind, face = fc.name }, d end
            end
        end
    end
    if best then
        startThump(z, best.t, best.kind, "stuck", best.face, tnow)
    else
        print(LOG .. "block stuck no target zid=" .. tostring(z:getOnlineID()) .. " state=" .. tostring(state)
            .. string.format(" at %.2f,%.2f", x, y))
    end
end

Events.OnCharacterCollide.Add(onCollide)

Events.OnZombieDead.Add(function(zombie)
    unflagFor(zombie, getTimestampMs(), true)
    _stuck[zombie] = nil
    _thumpClock[zombie] = nil
    _tail[zombie] = nil
    _shout[zombie] = nil
    for k, e in pairs(_act) do
        if e.z == zombie then _act[k] = nil end
    end
    for k, w in pairs(_watch) do
        if w.z == zombie then _watch[k] = nil end
    end
end)
