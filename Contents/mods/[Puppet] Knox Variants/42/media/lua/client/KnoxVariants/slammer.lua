-- 슬래머(돌진 특수좀비) 클라 처리. 설계는 shared/KnoxSlammer.lua 머리 주석 참고.
--
-- 서버가 방송한 단계를 받아 모든 클라가 자기 쪽 좀비에 애니메이션 단계 변수를 세운다.
-- 그 위에 클라 역할에 따라:
--   * 소유 클라(MP 에서 isRemoteZombie()=false, SP 는 항상):
--       warn/sprint/recovery 동안 AI 이동을 멈추고(바닐라 no-op 상태 S.HOLD_STATE 로 전환),
--       방향은 원본과 같이: warn 은 대상을 계속 바라보고(TRACK_TARGET), sprint 는 시작 순간 이 클라에서
--       본 대상 쪽으로 한 번 잡아 유지하고, recovery 는 들어올 때 방향을 유지한다(LOCK_ON_ENTER).
--       돌진 이동은 sprint 노드 클립(원본 Zombie_KnoxSlammer_Sprint)의 루트모션.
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
--.
--     예고 클립 재생 위치는 S.VAR_PROGRESS 로 넘긴다(원본 ActionProgress).
--   * 소유 클라: 돌진 단계가 아닐 때 낮은 울타리는 넘지 않고 해머링으로 치고, 막혀 멈추면 대상 쪽 면을 친다
--     (아래 '낮은 울타리·막힘 해머링' 절). 해머링 중엔 주먹이 닿는 시각마다 서버에 ThumpHit 를 보낸다.
--   * 모든 클라: 서버가 ThumpBroken(해머링으로 대상 파괴)을 보내면 꼬리 클립을 끝까지 튼다.
--     소유 클라는 그동안 제자리에 고정한다(아래 '해머링 타격 보고·꼬리 클립' 절).
--   * 소유 클라: sprint 중 자기 쪽 위치로 S.CHARGE_DISTANCE 칸을 가면 서버에 Arrive 를 보내고
--     바로 recovery 로 넘어간다(서버 위치는 늦게 따라와 서버만 재면 한참 더 간다).
--   [12-09 공격 체계 개편]
--   * 피격(세 공격 공통 knockLocal): 회전 전 시선으로 앞뒤를 정하고 기준선 ±30° 로 날아갈 방향을 맞춘 뒤 필요한 만큼만
--     돌린다. 서 있음·넘어지는 중은 bumped, 일어나는 중·앉기·가구 앉기는 knockeddown 으로 넣고 피격 클립 변수를 세운다.
--     대쉬슬램은 맞은 순간 직접, 도어·그라운드슬램은 서버 Knock 방송을 받아 넘어진다. 다른 클라는 Knock 로 변수만 세운다.
--   * 도어슬램(대상 클라): 슬래머가 자기 로컬 플레이어를 노리며 attack 에 들어가면 1.71초 뒤 바닐라 물기 관문 -> DoorHit.
--   * 그라운드슬램: 소유 클라가 거리 맞춤으로 좌표를 밀고(막히면 멈춤 -> 착지 때 GroundLand), 모든 클라가 착지 때
--     자기 로컬 플레이어가 반경 안이면 상태와 함께 GroundHit.
--   * 모든 클라: 로컬 플레이어 슬램 상태(floor/getup/standing)가 바뀌면 PState 를 보낸다.
--   * 소유 클라: 바닐라가 바닥 플레이어를 먹기 대상으로 잡으면 푼다.

require "KnoxSlammer"
require "KnoxScorpia"

local S  = KnoxSlammer
local PH = S.PH
local LOG = "[KnoxVariants][Slammer] "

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
local _knockPush = {} -- [IsoPlayer] = { t0, x0, y0, dx, dy, dist, kind, done }  knockeddown 경로 넉백 직접 밀기 (knockPush)
local _knockEnd = {}  -- [IsoPlayer] = { t, x, y, dx, dy, dist, kind }  넘어진 순간 위치·날아가는 방향 (그라운드슬램 콤보 조준)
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

-- 고정을 풀고 현재 애니메이션 상태에 맞는 바닐라 AI 상태로 되돌린다.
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

-- 밴시 포효(client/KnoxVariants/banshee.lua)가 같은 고정·해제를 쓴다.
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

-- ── 예고음 ──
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
    -- 착지 전에 그라운드슬램이 끊기면 내려찍는 소리도 끊는다 (충격만 따로 들리지 않게)
    if e.gsndH and not e.gland and e.z then
        local z, h = e.z, e.gsndH
        pcall(function() z:getEmitter():stopSound(h) end)
        print(LOG .. "ground sound stopped (interrupted) zid=" .. tostring(e.zid))
    end
    e.gsndH = nil
    release(e, "end")
    clearAnim(e.z)
    _act[k] = nil
    if e.z and isOwner(e.z) then
        _watch[k] = { z = e.z, zid = e.zid, untilMs = getTimestampMs() + WATCH_MS, lastLog = 0 }
    end
    print(LOG .. "end zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq) .. " reason=" .. tostring(reason))
end

-- ── 피격: 넘어뜨림 (세 공격 공통) ───────────────────────────────────────────────
-- 피격 클립 변수(S.VAR_PLAYER_FALL, STRING)를 세우면 AnimSets/player/{bumped,knockeddown}/KnoxSlammer*.xml 노드가
-- 바닐라 넘어짐 클립을 덮는다. 맞은 클라가 직접 세우고, 다른 클라는 서버 Knock 방송을 받아 세운다.
-- 피격 상태(bumped·bumped-bump·knockeddown)를 벗어나면 OnTick 이 지운다.
local FALL_STATES = { bumped = true, ["bumped-bump"] = true, knockeddown = true }
-- bumped 전이가 없고 knockeddown 전이(bknockeddown)만 있는 상태 (바닐라 actiongroups/player/*/to_knockeddown.xml)
local KNOCKDOWN_ROUTE = { getup = true, sitonground = true, ["sitonground-sitting"] = true,
                          ["sitonground-sitting-warmhands"] = true, sitonfurniture = true }
local PI = 3.14159265358979
local KNOCK_MAX_RAD = S.KNOCK_MAX_DEG * PI / 180

local function markFall(player, kind)
    -- 같은 피격 상태에서 같은 종류로 다시 맞으면 "_r" 노드로 바꿔 클립을 처음부터 다시 튼다
    local cur = player:getVariableString(S.VAR_PLAYER_FALL)
    local st = S.normState(player:getCurrentActionContextStateName())
    local v = kind
    if FALL_STATES[st or ""] and cur == kind then v = kind .. "_r" end
    player:setVariable(S.VAR_PLAYER_FALL, v)
    _fallVar[player] = getTimestampMs()
    return v
end

local function unit(x, y)
    if not x or not y then return nil, nil end
    local l = math.sqrt(x * x + y * y)
    if l < 0.0001 then return nil, nil end
    return x / l, y / l
end

local function wrapAngle(a)
    while a > PI do a = a - 2 * PI end
    while a < -PI do a = a + 2 * PI end
    return a
end

local function deg(a) return string.format("%.0f", a * 180 / PI) end

-- 날아가는 방향 (shared/KnoxSlammer.lua S.KNOCK_MAX_DEG 주석).
--   zx, zy: 슬래머 위치, bx, by: 기준선. 반환 side("front"|"back"), 날아갈 방향 dx,dy, 플레이어가 볼 방향 fx2,fy2, 로그
--   [이전 bumpFall] 슬래머 forward 로 먼저 돌린 뒤 isBehind 로 앞뒤를 정해서 돌린 뒤라 거의 항상 뒤 피격이었다.
--   지금은 회전 전 시선으로 앞뒤를 정하고, 필요한 만큼만 돌린다.
local function knockDir(player, zx, zy, bx, by)
    local f = player:getForwardDirection()
    local fx, fy = unit(f:getX(), f:getY())
    if not fx then fx, fy = 1, 0 end
    local wx, wy = zx - player:getX(), zy - player:getY()
    local side = (fx * wx + fy * wy > 0.0001) and "front" or "back"
    local cx, cy = fx, fy
    if side == "front" then cx, cy = -fx, -fy end
    local ubx, uby = unit(bx, by)
    if not ubx then ubx, uby = cx, cy end
    local ab = math.atan2(uby, ubx)
    local diff = wrapAngle(math.atan2(cy, cx) - ab)
    if diff > KNOCK_MAX_RAD then diff = KNOCK_MAX_RAD elseif diff < -KNOCK_MAX_RAD then diff = -KNOCK_MAX_RAD end
    local ad = ab + diff
    local dx, dy = math.cos(ad), math.sin(ad)
    local nfx, nfy = dx, dy
    if side == "front" then nfx, nfy = -dx, -dy end
    local rot = math.abs(wrapAngle(math.atan2(nfy, nfx) - math.atan2(fy, fx)))
    local info = "side=" .. side .. " face=" .. deg(math.atan2(fy, fx)) .. " base=" .. deg(ab)
        .. " cand=" .. deg(math.atan2(cy, cx)) .. " final=" .. deg(ad) .. " rot=" .. deg(rot)
    return side, dx, dy, nfx, nfy, info
end

-- 넘어진 순간 기록: 그라운드슬램이 S.GROUND_PREDICT_MS 안에 발동하면 날아가서 멈출 지점을 찍는다(groundStart)
local function recordKnockEnd(player, kind, dx, dy)
    local base = kind and string.gsub(kind, "_r$", "") or nil
    local dist = base and S.KNOCK_DIST[base]
    if not dist or not dx or not dy then return end
    _knockEnd[player] = { t = getTimestampMs(), x = player:getX(), y = player:getY(), dx = dx, dy = dy,
                          dist = dist, kind = base }
end

-- knockeddown 경로 넉백: 엔진이 그 상태의 클립 루트모션을 버리므로(S.KNOCK_CURVE 주석) 로컬 플레이어를 직접 민다.
-- 이동은 엔진 루트모션과 같은 moveUnmodded 로 넣어 벽·오브젝트 충돌을 엔진이 처리하게 한다.
-- 원격 플레이어는 밀지 않는다(그 플레이어의 클라가 밀고 위치가 동기화된다).
local KNOCK_PUSH_GRACE_MS = 500   -- knockeddown 진입 전(getup 등)에는 상태로 끊지 않는다

local function knockPushStart(player, kind, dx, dy)
    local base = kind and string.gsub(kind, "_r$", "") or nil
    local dist = base and S.KNOCK_DIST[base]
    if not dist or not S.KNOCK_CURVE[base] or not dx or not dy then
        print(LOG .. "knock push skipped player=" .. tostring(player:getUsername()) .. " kind=" .. tostring(kind))
        return
    end
    _knockPush[player] = { t0 = getTimestampMs(), x0 = player:getX(), y0 = player:getY(), dx = dx, dy = dy,
                           dist = dist, kind = base, done = 0 }
    print(LOG .. "knock push start player=" .. tostring(player:getUsername()) .. " kind=" .. tostring(base)
        .. string.format(" dist=%.2f dir=%.2f,%.2f at %.2f,%.2f", dist, dx, dy, player:getX(), player:getY()))
end

local function knockPushEnd(player, e, why)
    _knockPush[player] = nil
    local mx, my = player:getX() - e.x0, player:getY() - e.y0
    print(LOG .. "knock push end player=" .. tostring(player:getUsername()) .. " kind=" .. tostring(e.kind)
        .. " why=" .. tostring(why) .. string.format(" pushed=%.2f/%.2f moved=%.2f", e.done, e.dist, math.sqrt(mx * mx + my * my))
        .. " age=" .. tostring(getTimestampMs() - e.t0))
end

-- OnPlayerUpdate (로컬 플레이어): 엔진이 루트모션을 넣는 것과 같은 갱신 단계에서 이번 틱 몫만큼 민다
local function knockPushTick(player)
    local e = _knockPush[player]
    if not e then return end
    if player:isDead() or player:getVehicle() then knockPushEnd(player, e, "dead/vehicle") return end
    local age = getTimestampMs() - e.t0
    local st = S.normState(player:getCurrentActionContextStateName())
    if age > KNOCK_PUSH_GRACE_MS and st ~= "knockeddown" then knockPushEnd(player, e, "state=" .. tostring(st)) return end
    local want = e.dist * S.knockFrac(e.kind, age)
    local step = want - e.done
    if step > 0 then
        player:moveUnmodded(e.dx * step, e.dy * step)
        e.done = want
    end
    if e.done >= e.dist then knockPushEnd(player, e, "done") end
end

local function kindOf(src, side)
    if src == "charge" then return "charge_" .. side end
    return "ground_" .. side   -- 그라운드슬램·도어슬램은 같은 클립
end

-- 슬래머 위치·기준선. 슬래머를 이 클라에서 못 찾으면 기준선 반대쪽에 있다고 본다.
--   bx,by 가 비었으면(도어슬램) 슬래머가 보는 방향
local function knockGeometry(player, z, bx, by)
    local ubx, uby = unit(tonumber(bx), tonumber(by))
    if not ubx and z then
        local f = z:getForwardDirection()
        ubx, uby = unit(f:getX(), f:getY())
    end
    local zx, zy
    if z then
        zx, zy = z:getX(), z:getY()
    elseif ubx then
        zx, zy = player:getX() - ubx, player:getY() - uby
    else
        zx, zy = player:getX(), player:getY()
    end
    return zx, zy, ubx, uby
end

-- 자기 로컬 플레이어를 넘어뜨린다. 반환: 피격 클립 종류(로그용), 못 넘어뜨리면 nil
local function knockLocal(player, z, src, bx, by)
    local zid = z and z:getOnlineID() or -1
    if player:isDead() or player:getVehicle() then
        print(LOG .. "knock skipped player=" .. tostring(player:getUsername()) .. " src=" .. tostring(src)
            .. " dead=" .. tostring(player:isDead()) .. " vehicle=" .. tostring(player:getVehicle() ~= nil))
        return nil
    end
    if KnoxScorpia.isCaught(player) then
        print(LOG .. "knock skipped player=" .. tostring(player:getUsername()) .. " src=" .. tostring(src) .. " caught by scorpia")
        return nil
    end
    local zx, zy, ubx, uby = knockGeometry(player, z, bx, by)
    local side, dx, dy, nfx, nfy, info = knockDir(player, zx, zy, ubx, uby)
    print(LOG .. "knock dir zid=" .. tostring(zid) .. " src=" .. tostring(src) .. " " .. info)
    player:setTargetAndCurrentDirection(nfx, nfy)
    local st = S.normState(player:getCurrentActionContextStateName()) or ""
    local kind = markFall(player, kindOf(src, side))
    local route
    local push = false   -- knockeddown 경로: 엔진이 루트모션을 버리므로 직접 민다(knockPush)
    if player:isSittingOnFurniture() or st == "sitonfurniture" then
        -- 가구 앉기: 바닐라 sitonfurniture -> knockeddown 전이의 exit 는 HitReaction 이 비면 의자 점유(setSatChair)를
        -- 안 푼다(PlayerSitOnFurnitureState.exit). 바닐라 피격 경로와 같은 abortSitting 으로 먼저 푼다.
        PlayerSitOnFurnitureState.instance():abortSitting(player)
        player:setKnockedDown(true)
        route = "knockeddown(furniture)"
        push = true
    elseif KNOCKDOWN_ROUTE[st] then
        -- 앉아 있던 채로 일어나면 getup 이 앉기에서 일어나는 클립(fromSitOnGround)을 고르므로 앉기를 끈다
        if player:isSitOnGround() then player:setSitOnGround(false) end
        player:setKnockedDown(true)
        route = "knockeddown(" .. st .. ")"
        push = true
    elseif st == "knockeddown" then
        route = "restart(knockeddown)"   -- 변수만 바뀌어 노드가 바뀐다
        push = true
    elseif st == "onground" then
        route = "skip(onground)"
    else
        player:clearVariable("BumpFallType")
        player:setBumpType("stagger")
        player:setBumpDone(false)
        player:setBumpFall(true)
        if z then player:setBumpedChr(z) end
        player:setBumpFallType(side == "front" and "pushedFront" or "pushedBehind")
        if st == "bumped" then
            route = "restart(bumped)"   -- 이미 넘어지는 중: 변수만 바뀌어 노드가 바뀐다
        else
            player:reportEvent("wasBumped")
            route = "bumped(" .. st .. ")"
        end
    end
    if route ~= "skip(onground)" then recordKnockEnd(player, kind, dx, dy) end
    if push then
        knockPushStart(player, kind, dx, dy)
    elseif _knockPush[player] then
        knockPushEnd(player, _knockPush[player], "rerouted")   -- bumped 로 다시 맞음: 엔진 루트모션에 맡긴다
    end
    print(LOG .. "knock zid=" .. tostring(zid) .. " src=" .. tostring(src) .. " player=" .. tostring(player:getUsername())
        .. " kind=" .. tostring(kind) .. " route=" .. route
        .. string.format(" fly=%.2f,%.2f", dx, dy))
    return kind
end
S.knockLocal = knockLocal
Events.OnPlayerUpdate.Add(knockPushTick)

local function playerByOnlineID(pid)
    if not pid then return nil end
    if getPlayerByOnlineID then
        local p = getPlayerByOnlineID(pid)
        if p then return p end
    end
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p and p:getOnlineID() == pid then return p end
    end
    return nil
end

-- 서버 Knock 방송 (SP 는 서버 Lua 가 player·zombie 를 같이 넘긴다)
S.clientKnock = function(args, pobj, zobj)
    args = args or {}
    local pid = tonumber(args["pid"])
    local src = args["src"]
    local zid = tonumber(args["zid"])
    local p = pobj or playerByOnlineID(pid)
    if not p then
        print(LOG .. "knock for pid=" .. tostring(pid) .. " src=" .. tostring(src) .. " but player not on this client")
        return
    end
    local z = zobj or (zid and findZombie(zid))
    if p:isLocalPlayer() then
        if src == "charge" then return end   -- 대쉬슬램은 맞은 순간 이 클라가 이미 넘어뜨렸다(onCollide)
        knockLocal(p, z, src, args["bx"], args["by"])
    elseif not KnoxScorpia.isCaught(p) then
        local zx, zy, ubx, uby = knockGeometry(p, z, args["bx"], args["by"])
        local side, fdx, fdy = knockDir(p, zx, zy, ubx, uby)
        local kind = markFall(p, kindOf(src, side))
        recordKnockEnd(p, kind, fdx, fdy)
        print(LOG .. "remote knock player=" .. tostring(p:getUsername()) .. " src=" .. tostring(src)
            .. " kind=" .. tostring(kind) .. " zombie=" .. tostring(z ~= nil))
    end
end

-- 슬래머 몸에 부딪힌 자기 로컬 플레이어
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
    if not p:isLocalPlayer() or p:isDead() or p:getVehicle() or p:isZombiesDontAttack() then return end
    if e.hitLocal[p] then return end
    if not p:getCurrentSquare() then return end
    e.hitLocal[p] = true
    local kind = knockLocal(p, z, "charge", nil, nil)   -- 기준선 = 돌진 방향(슬래머가 보는 쪽)
    print(LOG .. "hit local player=" .. tostring(p:getUsername()) .. " zid=" .. tostring(e.zid)
        .. " seq=" .. tostring(e.seq) .. " kind=" .. tostring(kind))
    S.sendClaim(p, "Hit", { ["zid"] = e.zid, ["seq"] = e.seq }, z)
end

-- ── 충돌 (소유 클라) ─────────────────────────────────────────────────────────
-- 부딪힌 면: 충돌 플래그 중 돌진(앞) 방향과 가장 맞는 것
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

-- 돌진 거리(S.CHARGE_DISTANCE) 도달 (소유 클라): 서버에 알리고 바로 회복으로 넘어간다. 서버 recovery 통지가 오면 같은 단계라 그대로 잇는다.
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
    -- 정면 충돌이므로 뒤로 넘어진다
    knockDownNow(z, e.zid)
end

-- ── 그라운드슬램 (shared/KnoxSlammer.lua GROUND_* 주석) ─────────────────────────────
-- 발동 순간 1회: 이 클라에서 본 대상(서버 tid) 거리·방향을 잰다. 소유 클라는 그 방향을 보고(고정) 좌표를 민다.
--   거리 < GROUND_HAND_REACH 면 대상 쪽이 아니라 지금 보는 방향으로 뒤로 미끄러지며 뛴다.
-- 착지(GROUND_LAND_MS): 모든 클라가 자기 화면의 착지점(루트 앞 GROUND_HAND_REACH)과 자기 로컬 플레이어 거리를 재서
--   반경 안이면 자기 슬램 상태와 함께 GroundHit 를 보낸다(명중 굴림은 서버). 소유 클라는 길이 막혔으면 GroundLand 로
--   착지점을 보내 서버가 반경 안 파괴를 한다.
local function groundStart(e)
    local z = e.z
    e.gland, e.gpushed, e.gfrac, e.gblocked = false, 0, 0, false
    e.gsnd, e.gsndH, e.gcha = false, nil, false
    local t = warnTarget(e)
    local d, ux, uy = nil, nil, nil
    local aim = "now"
    if t then
        local tx, ty = t:getX(), t:getY()
        local ke = _knockEnd[t]
        if ke and getTimestampMs() - ke.t <= S.GROUND_PREDICT_MS then
            -- 콤보: 날아가는 중이면 멈출 지점을 찍는다 (이미 멈췄으면 거의 같은 자리)
            tx, ty = ke.x + ke.dx * ke.dist, ke.y + ke.dy * ke.dist
            aim = string.format("predict(%s %dms now=%.2f,%.2f)", ke.kind, getTimestampMs() - ke.t, t:getX(), t:getY())
        end
        local vx, vy = tx - z:getX(), ty - z:getY()
        d = math.sqrt(vx * vx + vy * vy)
        if d >= S.GROUND_HAND_REACH then ux, uy = unit(vx, vy) end
    end
    if not ux then
        local f = z:getForwardDirection()
        ux, uy = unit(f:getX(), f:getY())
        if not ux then ux, uy = unit(e.dx, e.dy) end
        if not ux then ux, uy = 1, 0 end
    end
    e.gdx, e.gdy = ux, uy
    e.gdist = d or S.GROUND_HAND_REACH
    e.gamount = e.gdist - S.GROUND_HAND_REACH
    e.gsx, e.gsy = z:getX(), z:getY()
    if isOwner(z) then faceDir(z, ux, uy) end
    print(LOG .. "ground start zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq) .. " owner=" .. tostring(isOwner(z))
        .. " target=" .. tostring(t and t:getUsername()) .. " dist=" .. string.format("%.2f", e.gdist)
        .. " push=" .. string.format("%.2f", e.gamount) .. string.format(" dir=%.2f,%.2f", ux, uy) .. " aim=" .. aim
        .. string.format(" at %.2f,%.2f", z:getX(), z:getY()))
end

-- 칸 경계 한 면을 지나갈 수 있는지: 벽·닫힌 문·막힌 창문·계단(isBlockedTo), 창문(열려 있어도), 넘는 울타리·담,
--   건너편 칸의 고체 오브젝트, 바닥 없는 칸이면 막힘
local function edgeOpen(a, b)
    if not a or not b then return false, "no square" end
    if a:isBlockedTo(b) then return false, "blocked" end
    if a:isWindowTo(b) then return false, "window" end
    if a:getHoppableTo(b) or a:getHoppableThumpableTo(b) then return false, "hoppable" end
    if b:isSolid() or b:isSolidTrans() then return false, "solid" end
    if not b:TreatAsSolidFloor() then return false, "no floor" end
    return true, nil
end

local function canStep(z, x0, y0, x1, y1)
    local sx0, sy0, sx1, sy1 = math.floor(x0), math.floor(y0), math.floor(x1), math.floor(y1)
    if sx0 == sx1 and sy0 == sy1 then return true, nil end
    local cell = getCell()
    local fz = math.floor(z:getZ())
    local a = cell:getGridSquare(sx0, sy0, fz)
    local b = cell:getGridSquare(sx1, sy1, fz)
    if sx0 ~= sx1 and sy0 ~= sy1 then
        -- 대각선: 두 갈래 중 하나라도 두 면이 다 트여 있으면 통과
        local m1 = cell:getGridSquare(sx1, sy0, fz)
        local m2 = cell:getGridSquare(sx0, sy1, fz)
        local ok1, w1 = edgeOpen(a, m1)
        if ok1 then ok1, w1 = edgeOpen(m1, b) end
        if ok1 then return true, nil end
        local ok2, w2 = edgeOpen(a, m2)
        if ok2 then ok2, w2 = edgeOpen(m2, b) end
        if ok2 then return true, nil end
        return false, "diag " .. tostring(w1) .. "/" .. tostring(w2)
    end
    return edgeOpen(a, b)
end

-- 착지 프레임까지 원본 전진 곡선을 정규화한 비율 (0~1)
local function groundFrac(el)
    if el >= S.GROUND_LAND_MS then return 1 end
    local c = S.GROUND_CURVE
    local n = #c
    local fr = el / 1000 * S.GROUND_FPS
    if fr < 0 then fr = 0 end
    local i = math.floor(fr)
    local w = fr - i
    local a = c[math.min(i + 1, n)]
    local b = c[math.min(i + 2, n)]
    local f = (a + (b - a) * w) / c[n]
    if f > 1 then f = 1 elseif f < 0 then f = 0 end
    return f
end

local function groundPush(e, tnow)
    if e.gblocked or e.gfrac >= 1 or not e.gamount or math.abs(e.gamount) < 0.001 then return end
    local z = e.z
    local frac = groundFrac(tnow - e.t0)
    local want = e.gamount * frac
    local step = want - e.gpushed
    e.gfrac = frac
    if math.abs(step) < 0.0005 then return end
    local x0, y0 = z:getX(), z:getY()
    local x1, y1 = x0 + e.gdx * step, y0 + e.gdy * step
    local ok, why = canStep(z, x0, y0, x1, y1)
    if ok then
        z:setX(x1)
        z:setY(y1)
        e.gpushed = want
    else
        e.gblocked = true
        print(LOG .. "ground push blocked zid=" .. tostring(e.zid) .. " why=" .. tostring(why)
            .. " pushed=" .. string.format("%.2f/%.2f", e.gpushed, e.gamount)
            .. string.format(" at %.2f,%.2f", x0, y0))
    end
end

local function groundLand(e, owner)
    local z = e.z
    local fx, fy = e.gdx, e.gdy
    if not owner or not fx then
        local f = z:getForwardDirection()
        fx, fy = unit(f:getX(), f:getY())
        if not fx then fx, fy = e.gdx or 1, e.gdy or 0 end
    end
    local lx, ly = z:getX() + fx * S.GROUND_HAND_REACH, z:getY() + fy * S.GROUND_HAND_REACH
    local lz = math.floor(z:getZ())
    print(LOG .. "ground land zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq) .. " owner=" .. tostring(owner)
        .. " blocked=" .. tostring(e.gblocked == true)
        .. " pushed=" .. string.format("%.2f/%.2f", e.gpushed or 0, e.gamount or 0)
        .. string.format(" land=%.2f,%.2f,%d", lx, ly, lz))
    if owner and e.gblocked then
        local reporter = getSpecificPlayer(0) or getPlayer()
        S.sendClaim(reporter, "GroundLand", { ["zid"] = e.zid, ["seq"] = e.seq, ["lx"] = lx, ["ly"] = ly, ["lz"] = lz }, z)
    end
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p and not p:isDead() and not p:isZombiesDontAttack() and math.floor(p:getZ()) == lz then
            local dx, dy = p:getX() - lx, p:getY() - ly
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= S.GROUND_HIT_RADIUS + 3 then
                local st = S.slamStateOf(p)
                local inside = d <= S.GROUND_HIT_RADIUS and not p:getVehicle()
                print(LOG .. "ground land check zid=" .. tostring(e.zid) .. " player=" .. tostring(p:getUsername())
                    .. " state=" .. st .. " anim=" .. tostring(p:getCurrentActionContextStateName())
                    .. " dist=" .. string.format("%.2f", d) .. " inside=" .. tostring(inside))
                if inside then
                    S.sendClaim(p, "GroundHit", { ["zid"] = e.zid, ["seq"] = e.seq, ["st"] = st,
                                                  ["d"] = string.format("%.2f", d) }, z)
                end
            end
        end
    end
end

-- 그라운드슬램 기합 흡·챠 (모든 클라): 좀비 목소리 채널. 그동안 바닐라 좀비 울음은 끈다(warn 예고음과 같은 방식).
--   단계가 바뀌거나 끝나면 clientHandler·finish 의 stopVocal 이 같이 멈춘다.
local function groundVocal(e, name, tag, tnow)
    local z = e.z
    stopVocal(e)
    e.muteVanilla = true
    muteVanillaVocal(z)
    local ok, h = pcall(function() return z:getEmitter():playVocals(name) end)
    if ok and h ~= nil and h ~= 0 then e.vocal = h end
    print(LOG .. "ground vocal " .. tag .. " zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq)
        .. " at=" .. tostring(tnow - e.t0) .. "ms owner=" .. tostring(isOwner(z)) .. " ok=" .. tostring(ok) .. " h=" .. tostring(h))
end

-- 내려찍는 소리 (모든 클라): 충격이 착지 순간에 오도록 S.GROUND_SOUND_LEAD_MS 먼저 낸다
local function groundSound(e, tnow)
    e.gsnd = true
    local z = e.z
    local ok, h = pcall(function() return z:getEmitter():playSound(S.GROUND_SOUND) end)
    if ok then e.gsndH = h end
    print(LOG .. "ground sound zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq) .. " at=" .. tostring(tnow - e.t0)
        .. "ms owner=" .. tostring(isOwner(z)) .. " ok=" .. tostring(ok) .. " h=" .. tostring(h))
end

local function groundTick(e, owner, policy, tnow)
    if owner and policy == "hold" then groundPush(e, tnow) end
    if not e.gsnd and tnow - e.t0 >= S.GROUND_LAND_MS - S.GROUND_SOUND_LEAD_MS then groundSound(e, tnow) end
    if not e.gcha and tnow - e.t0 >= S.GROUND_CHA_AT_MS then
        e.gcha = true
        groundVocal(e, S.GROUND_CHA_SOUND, "cha", tnow)
    end
    if not e.gland and tnow - e.t0 >= S.GROUND_LAND_MS then
        e.gland = true
        if owner and policy == "hold" then groundPush(e, tnow) end   -- 착지 순간 마지막 구간
        groundLand(e, owner)
    end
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

    -- 도어슬램 중 예고 거절 (소유 클라): DoorStart 가 서버에 닿기 전에 나간 예고. 도어슬램을 계속하고 서버가 취소한다.
    --   (해머링 꼬리 클립의 attack 은 도어슬램이 아니다. _tail 은 아래에서 선언되므로 꼬리 변수로 본다)
    if ph == PH.WARN and isOwner(z) and (not e or e.ph == nil or e.ph == PH.NONE)
        and S.normState(z:getCurrentActionContextStateName()) == "attack"
        and not z:getVariableBoolean(S.VAR_THUMP_TAIL) then
        local reporter = getSpecificPlayer(0) or getPlayer()
        S.sendClaim(reporter, "Reject", { ["zid"] = zid, ["seq"] = args["seq"], ["why"] = "doorslam" }, z)
        print(LOG .. "warn rejected (doorslam) zid=" .. tostring(zid) .. " seq=" .. tostring(args["seq"]))
        return
    end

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
    if ph == PH.GROUND then
        z:setVariable(S.VAR_PROGRESS, 0)   -- 그라운드슬램 클립 재생 위치 (AnimSets/zombie/*/KnoxSlammer_GroundSlam.xml)
        e.gstate = z:getCurrentActionContextStateName()
    end

    z:setVariable(S.VAR_PHASE, ph)
    if ph == PH.SPRINT then
        e.hitLocal = {}
        e.crashSent = false
        e.arriveSent = false
        e.sx, e.sy = z:getX(), z:getY()
        e.lx, e.ly, e.lastLog = z:getX(), z:getY(), e.t0
        -- 돌진 방향: 이 클라에서 본 대상 쪽으로 한 번 잡는다. 대상이 없으면 서버 방향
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
    elseif ph == PH.GROUND then
        groundStart(e)
        if changed then groundVocal(e, S.GROUND_HUP_SOUND, "hup", e.t0) end
    end
end

-- 서버 MP 수신
Events.OnServerCommand.Add(function(module, command, args)
    if module ~= S.NET then return end
    if command == "Phase" then
        S.clientHandler(args, nil)
    elseif command == "ThumpBroken" then
        if S.clientThumpBroken then S.clientThumpBroken(args, nil) end
    elseif command == "Knock" then
        S.clientKnock(args, nil, nil)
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
                    elseif e.ph == PH.GROUND then
                        faceDir(z, e.gdx, e.gdy)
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
            if e.ph == PH.GROUND then
                -- 재생 위치를 경과 시간으로 고정: 도중에 상태가 바뀌어 노드가 새로 떠도 같은 프레임에서 이어진다
                local gp = (tnow - e.t0) / S.GROUND_CLIP_MS
                if gp > 1 then gp = 1 elseif gp < 0 then gp = 0 end
                z:setVariable(S.VAR_PROGRESS, gp)
                local gs = z:getCurrentActionContextStateName()
                if gs ~= e.gstate then
                    print(LOG .. "ground state change zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq)
                        .. " " .. tostring(e.gstate) .. " -> " .. tostring(gs)
                        .. " progress=" .. string.format("%.2f", gp) .. " owner=" .. tostring(owner))
                    e.gstate = gs
                end
                groundTick(e, owner, policy, tnow)
            end
            if e.ph == PH.WARN then
                local pr = (tnow - e.t0) / S.WARN_MS
                if pr > 1 then pr = 1 elseif pr < 0 then pr = 0 end
                z:setVariable(S.VAR_PROGRESS, pr * S.WARN_CLIP_END)   -- 예고 클립 전체 (끝 직전까지)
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

    -- 피격 클립 변수 정리: 피격 상태(bumped·bumped-bump·knockeddown)를 벗어났으면(일어나기 시작) 끈다
    for p, t0 in pairs(_fallVar) do
        local age = tnow - t0
        local st = p and S.normState(p:getCurrentActionContextStateName())
        if not p or age > FALL_VAR_MAX_MS or (age > FALL_VAR_MIN_MS and not FALL_STATES[st or ""]) then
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
--   해머링 클립이 돈다. 즉시 파괴(확정)는 소유 클라 ThumpHit 보고를 받은 서버(server/KnoxSlammerServer.lua)가 하고,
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
-- 타격 보고 (소유 클라): thump 상태에 들어간 순간 해머링 노드(KnoxSlammer_Thump.xml)가 클립을 0프레임부터 튼다.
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
--   [12-09] 도어슬램(attack 상태, AnimSets/zombie/attack/KnoxSlammer_DoorSlam.xml)도 같은 ZAttack 클립·속도라
--   같은 시계로 낸다. attack 은 내려칠 때마다 ZombieBiteDone 으로 idle 로 끊겨 다음 공격에서 시계가 다시 시작한다.
--   해머링 꼬리 클립(_tail, attack 폴더에도 깔림)이 도는 동안의 attack 은 도어슬램이 아니라 제외한다.
--   기합은 타격 판정 전에 나므로 헛스윙에도 난다.
--   첫 기합 = 진입 + S.THUMP_HIT_MS - S.THUMP_SHOUT_LEAD_MS (소리 최대가 주먹이 닿는 순간), 이후 S.THUMP_PERIOD_MS 마다.
--   비소유 클라도 자기 화면의 thump 상태(소유 클라 상태를 따라감)에서 클립이 시작되므로 자기 시계로 맞춘다.
--   돌진 단계 중 thump 는 해머링이 아니므로 내지 않는다. 바닐라 좀비 울음은 그 순간 끈다(warn 예고음과 같은 방식).
local _shout = {}   -- [IsoZombie] = { t0, nextMs, n, state }

function S.clientThumpShoutUpdate(z)
    if z:isDead() then _shout[z] = nil return end
    local tnow = getTimestampMs()
    local state = S.normState(z:getCurrentActionContextStateName())
    local ph = z:getVariableString(S.VAR_PHASE)
    local charging = ph ~= nil and ph ~= "" and ph ~= PH.NONE
    local door = state == "attack" and not _tail[z]
    if (state ~= "thump" and not door) or charging then _shout[z] = nil return end
    local s = _shout[z]
    if s and s.state ~= state then s = nil end   -- thump <-> attack 로 바로 넘어가면 새 클립이라 시계를 다시 잡는다
    -- 도어슬램은 1.3배 빠르다 (shared DOOR_HIT_MS·DOOR_PERIOD_MS)
    local hitMs = door and S.DOOR_HIT_MS or S.THUMP_HIT_MS
    local period = door and S.DOOR_PERIOD_MS or S.THUMP_PERIOD_MS
    if not s then
        _shout[z] = { t0 = tnow, nextMs = tnow + hitMs - S.THUMP_SHOUT_LEAD_MS, n = 0, state = state }
        return
    end
    if tnow < s.nextMs then return end
    s.n = s.n + 1
    s.nextMs = s.nextMs + period
    if s.nextMs <= tnow then s.nextMs = tnow + period end
    muteVanillaVocal(z)
    local ok, h = pcall(function() return z:getEmitter():playVocals(S.THUMP_SHOUT_SOUND) end)
    print(LOG .. "thump shout zid=" .. tostring(z:getOnlineID()) .. " src=" .. (door and "door" or "thump") .. " n=" .. s.n .. " at=" .. tostring(tnow - s.t0)
        .. "ms owner=" .. tostring(isOwner(z)) .. " ok=" .. tostring(ok) .. " h=" .. tostring(h))
end

-- ── 도어슬램 (shared/KnoxSlammer.lua DOOR_* 주석) ─────────────────────────────────
-- 대상 플레이어의 클라(모든 클라가 자기 로컬 플레이어만)가 판정한다: 그 클라 화면에서 슬래머가 attack(-network)에
--   들어간 순간 도어슬램 노드가 ZAttack 을 0프레임부터 틀므로, 진입 + S.DOOR_HIT_MS 에 바닐라 물기 관문을 검사한다.
--   관문 실패 = 헛스윙(로그만). 통과 = 서버에 DoorHit (옆 밀치기 75%·무상처 굴림·부상은 서버).
--   대상 = 슬래머의 target 이 이 클라 로컬 플레이어. 비어 있으면 1칸 안 가장 가까운 로컬 플레이어(로그에 fallback).
-- 먹기 차단 (소유 클라): 바닐라 AttackState.exit 는 대상이 바닥이면 setEatBodyTarget(대상) 을 걸어 eatbody 로 간다.
--   살아 있는 플레이어면 바로 풀어 그라운드슬램에 맡긴다(죽은 플레이어는 바닐라대로 먹는다).
local _door = {}   -- [IsoZombie] = { t0, p, done }

local function doorTargetOf(z)
    local t = z:getTarget()
    if t and instanceof(t, "IsoPlayer") and t:isLocalPlayer() and not t:isDead() and not t:isZombiesDontAttack() then return t, false end
    local best, bestD = nil, S.DOOR_REACH
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p and not p:isDead() and not p:isZombiesDontAttack() then
            local d = z:DistTo(p)
            if d <= bestD then best, bestD = p, d end
        end
    end
    return best, best ~= nil
end

-- 바닐라 AttackState.triggerPlayerReaction 관문. 반환: 통과 여부, 이유, 밀치기("none"|"side"), 거리, 옆
-- 바닐라는 바닥 대상을 물지 않지만(isOnFloor 면 먹기로 감) 도어슬램은 바닥·기상 중 대상도 때린다.
--   그라운드슬램이 우선: 쿨타임이 끝나 있으면 서버가 attack 중에도 그라운드슬램을 먼저 시작하고, 그때 온 DoorHit 는
--   단계(phase) 검사에서 버려진다. 그래서 바닥 대상에 도어슬램이 실제로 들어가는 건 그라운드슬램 쿨타임 중뿐이다.
local function doorGate(z, p)
    local d = z:DistTo(p)
    local side = p:testDotSide(z)
    if d > S.DOOR_REACH then return false, "too-far", "none", d, side end
    local isFront, isBack = side == "FRONT", side == "BEHIND"
    local shove = "none"
    -- isDoShove 는 밀치기 입력 때 켜지고 SwipeStatePlayer.exit 에서만 꺼진다. 넘어진·기상 중에 밀치기 키를 눌러
    --   공격 상태로 못 들어가면 켜진 채 남아, 가만히 서 있어도 정면 타격이 전부 shove-front 로 막힌다(12-09 영상).
    --   실제로 밀치는 중(SwipeStatePlayer)일 때만 밀치기로 본다.
    local shoving = p:isDoShove() and p:getCurrentState() == SwipeStatePlayer.instance()
    if p:isDoShove() and not shoving then
        print(LOG .. "doorslam stale shove flag player=" .. tostring(p:getUsername())
            .. " state=" .. tostring(p:getCurrentActionContextStateName()))
    end
    if shoving then
        if isFront and not p:isAimAtFloor() then return false, "shove-front", "none", d, side end
        if not isFront and not isBack then shove = "side" end   -- 서버가 75% 굴림
    end
    if math.abs(z:getZ() - p:getZ()) >= S.DOOR_HEIGHT then return false, "height", shove, d, side end
    local res = LosUtil.lineClear(getCell(), math.floor(z:getX()), math.floor(z:getY()), math.floor(z:getZ()),
        math.floor(p:getX()), math.floor(p:getY()), math.floor(p:getZ()), false)
    local rs = tostring(res)
    if rs == "Blocked" or rs == "ClearThroughClosedDoor" then return false, "los-" .. rs, shove, d, side end
    local psq, zsq = p:getSquare(), z:getCurrentSquare()
    if not psq or not zsq then return false, "no-square", shove, d, side end
    if psq:isSomethingTo(zsq) then return false, "wall-door-window-between", shove, d, side end
    return true, "ok", shove, d, side
end

local function doorStop(z, why)
    local c = _door[z]
    if not c then return end
    _door[z] = nil
    if not c.done then
        print(LOG .. "doorslam clock end zid=" .. tostring(z:getOnlineID()) .. " ms=" .. tostring(getTimestampMs() - c.t0)
            .. " why=" .. tostring(why))
    end
end

local function doorUpdate(z, tnow, state, charging)
    if state ~= "attack" or charging or _tail[z] then doorStop(z, "state " .. tostring(state)) return end
    local c = _door[z]
    if not c then
        local p, fallback = doorTargetOf(z)
        if not p then return end
        _door[z] = { t0 = tnow, p = p, done = false }
        print(LOG .. "doorslam clock start zid=" .. tostring(z:getOnlineID()) .. " target=" .. tostring(p:getUsername())
            .. " fallback=" .. tostring(fallback) .. " owner=" .. tostring(isOwner(z))
            .. " dist=" .. string.format("%.2f", z:DistTo(p)))
        return
    end
    if c.done or tnow - c.t0 < S.DOOR_HIT_MS then return end
    c.done = true
    local p = c.p
    if not p or p:isDead() or p:isZombiesDontAttack() then return end
    local ok, why, shove, d, side = doorGate(z, p)
    print(LOG .. "doorslam hit zid=" .. tostring(z:getOnlineID()) .. " player=" .. tostring(p:getUsername())
        .. " gate=" .. why .. " shove=" .. shove .. " side=" .. tostring(side) .. " pstate=" .. S.slamStateOf(p)
        .. " dist=" .. string.format("%.2f", d) .. " late=" .. tostring(tnow - c.t0 - S.DOOR_HIT_MS) .. "ms"
        .. (ok and "" or " -> whiff"))
    if ok then
        -- 자기 화면 좌표를 같이 보낸다: 서버는 이 좌표로만 거리를 본다(바닐라 ZombieHitPlayerPacket 방식)
        S.sendClaim(p, "DoorHit", { ["zid"] = z:getOnlineID(), ["shove"] = shove, ["d"] = string.format("%.2f", d),
            ["zx"] = z:getX(), ["zy"] = z:getY(), ["px"] = p:getX(), ["py"] = p:getY() }, z)
    end
end

local function eatGuard(z)
    local eb = z:getEatBodyTarget()
    if eb and instanceof(eb, "IsoPlayer") and not eb:isDead() then
        z:setEatBodyTarget(nil, false)
        -- 바닐라 AttackState.exit 는 먹기 대상을 걸면서 target 을 비운다. 그대로 두면 누운 플레이어 앞에서 멍하니 선다.
        --   대상을 되돌리고 idle 로 떨어지면 다시 쫓게 한다 (그라운드슬램 쿨타임 중 도어슬램으로 때리러 가야 한다)
        local retarget = z:getTarget() == nil
        if retarget then
            z:setTarget(eb)
            _pendingChase[z] = { t = getTimestampMs(), from = "eat" }
        end
        print(LOG .. "eat body cleared zid=" .. tostring(z:getOnlineID()) .. " player=" .. tostring(eb:getUsername())
            .. " anim=" .. tostring(z:getCurrentActionContextStateName()) .. " retarget=" .. tostring(retarget))
    end
end

-- 도어슬램 시작 보고 (소유 클라): attack 진입마다 한 번 DoorStart -> 서버가 S.DOOR_BLOCK_MS 동안 대쉬슬램 예고를 막는다.
--   attack -> idle 로 한 번씩 끊기므로 매 내려치기마다 다시 보낸다. 해머링 꼬리 클립·돌진 단계의 attack 은 제외.
local _doorSent = {}   -- [IsoZombie] = true
local function doorStartReport(z, state, charging)
    if state ~= "attack" or charging or _tail[z] then
        if _doorSent[z] then
            -- 도어슬램 한 번이 끝났다: 서버가 미뤄둔 그라운드슬램을 이때 검사한다 (그라운드는 시작 중인 도어슬램을 끊지 않는다)
            local reporter = getSpecificPlayer(0) or getPlayer()
            S.sendClaim(reporter, "DoorEnd", { ["zid"] = z:getOnlineID() }, z)
            print(LOG .. "door end sent zid=" .. tostring(z:getOnlineID()) .. " state=" .. tostring(state)
                .. " charging=" .. tostring(charging))
        end
        _doorSent[z] = nil
        return
    end
    if _doorSent[z] then return end
    _doorSent[z] = true
    local reporter = getSpecificPlayer(0) or getPlayer()
    S.sendClaim(reporter, "DoorStart", { ["zid"] = z:getOnlineID() }, z)
    print(LOG .. "door start sent zid=" .. tostring(z:getOnlineID()))
end

-- client/KnoxVariants/variants.lua 의 슬래머 OnZombieUpdate 가 모든 클라에서 매 프레임 부른다.
function S.clientSlammerUpdate(z)
    if z:isDead() then _door[z] = nil _doorSent[z] = nil return end
    local tnow = getTimestampMs()
    local state = S.normState(z:getCurrentActionContextStateName())
    local ph = z:getVariableString(S.VAR_PHASE)
    local charging = ph ~= nil and ph ~= "" and ph ~= PH.NONE
    doorUpdate(z, tnow, state, charging)
    if isOwner(z) then
        eatGuard(z)
        doorStartReport(z, state, charging)
    end
end

-- ── 자기 슬램 상태 보고 (모든 클라, 로컬 플레이어) ──────────────────────────────────────
-- 서버가 그라운드슬램 발동(바닥 상태)·대쉬슬램 제외에 쓴다. 바뀔 때만 보낸다. SP 는 서버가 직접 읽는다.
local _pst = {}   -- [IsoPlayer] = "floor"|"getup"|"standing"
-- 슬래머에게 넘어진 뒤 일어나는 중의 isOnFloor 끄기: knockeddown 경로(PlayerKnockedDown.exit)는 setOnFloor(true) 로
--   일어나기에 넘기고 PlayerGetUpState.exit 에서야 끈다. 그동안 바닐라 getShouldAttack 이 "바닥 + BumpedState 아님"으로
--   좀비의 target 을 버려(IsoZombie.java:1096) 슬래머가 멈춰 선다. bumped 경로(BumpedState.exit 가 끔)와 맞춘다.
local GETUP_FLOOR_FIX_MS = 15000
Events.OnPlayerUpdate.Add(function(p)
    if not p or not p:isLocalPlayer() then return end
    local ke = _knockEnd[p]
    if ke and p:isOnFloor() and S.normState(p:getCurrentActionContextStateName()) == "getup"
        and getTimestampMs() - ke.t < GETUP_FLOOR_FIX_MS then
        p:setOnFloor(false)
        print(LOG .. "getup onFloor cleared player=" .. tostring(p:getUsername()) .. " kind=" .. tostring(ke.kind)
            .. " age=" .. tostring(getTimestampMs() - ke.t))
    end
    local st = S.slamStateOf(p)
    if _pst[p] == st then return end
    _pst[p] = st
    if isClient() then
        sendClientCommand(p, S.NET, "PState", { ["st"] = st })
    end
    print(LOG .. "pstate player=" .. tostring(p:getUsername()) .. " st=" .. st
        .. " anim=" .. tostring(p:getCurrentActionContextStateName()))
end)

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

-- client/KnoxVariants/variants.lua 의 슬래머 OnZombieUpdate 가 매 프레임 부른다.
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
    _door[zombie] = nil
    for k, e in pairs(_act) do
        if e.z == zombie then _act[k] = nil end
    end
    for k, w in pairs(_watch) do
        if w.z == zombie then _watch[k] = nil end
    end
end)
