-- 스콜피아 스팅 (B42, 클라): 워닝 -> 피어스 -> 리트리브 -> 마무리나 취소의 진행과, 찔린 플레이어. 규칙·수치는 shared/KnoxScorpia.lua 머리 주석.
--
--   M.begin(e)               : 워닝을 시작한 기록 e 를 채운다 (scorpia.lua 가 부른다)
--   M.step(z, e, now, owner) : 이번 업데이트에 틀 클립. 반환: 클립, 재생 위치(0~1), 거리 섞기 값. 끝났으면 nil, 이유
--   M.ended(z, e, why, owner): 끝나거나 끊겼다. 소리를 끄고 끌려오던 내 플레이어를 놓는다
--   M.absorbs(e)             : 지금 맞아도 비틀거리지 않는 단계인지 (거두기·마무리·반동 버티기)
--   M.targetOf, M.canBeHit   : 표적 고르기와 맞을 수 있는 사람인지. 중거리 공격(scorpia_mid.lua)도 쓴다. down = true 면 누웠거나 일어나는 사람도 친다
--   M.knock(p, zid, mine, x, y, dx, dy, dist) : 중거리 공격에 맞았다. (dx, dy) 쪽으로 dist 칸 밀려나며 넘어진다
--
-- 기록 e 에 붙는 값: phase = "warn" | "pierce" | "pull" | "retrieve"(거두기) | "slash"(마무리) | "recoil"(반동 버티기),
--   t0 = 워닝 시작, t1 = 피어스 시작, tr = 마지막 단계 시작, dx·dy = 쏜 방향, d = 겨눈 거리(맞은 뒤에는 지금 단계를 시작할 때 떨어진 거리),
--   locked = 칠 자리가 고정됐다 (그 전의 dx·dy·d 는 소유 클라가 표적을 따라보며 바꾼다),
--   caught = 찔린 플레이어, cap = 끌려올 거리, pullMs = 다 끌려오는 데 걸리는 시간, dragAt = 끌기 시작, fin = 마무리까지 간다,
--   freed = 중간에 풀려난 때까지 끈 시간(ms), shoved = 밀치고 벗어났다
-- 중간에 풀려나지 않으면 마무리와 취소는 모든 클라가 dragAt + pullMs 에 스스로 시작한다 (서버 알림을 기다리지 않는다).
--
-- [찔린 사람] 바닐라 bumped 상태에 넣고 BumpFall 을 켜 둔다. 이 상태에서는 엔진이 이동과 문 열기를 막고, 피격 동작으로 가는 길이 없어서
--   다른 좀비에게 맞아도 피해만 들어온다 (actiongroups/player/bumped/to_hitreaction.xml: BumpFall 이면 안 감. 쌓인 값은 IsoPlayer.postupdate 가 지운다).
--   모드의 actiongroups 는 게임이 읽지 않으므로 전용 상태는 만들 수 없다.
--   동작은 AnimSets/player/bumped/KnoxSting_*.xml 이 KnoxStingAnim(STRING)으로 고르고 KnoxSting<이름>T(0~1)로 재생 위치를 정한다.
--   마무리에 맞으면 같은 bumped 안에서 쓰러지는 동작을 틀고, 다 쓰러지면 BumpFallAnimFinished 로 바닐라 일어나기로 넘긴다 (cultist_throw.lua 와 같은 방법).
--   남의 플레이어도 같은 식으로 옮긴다: bumped 인 원격 플레이어는 엔진이 위치를 맞춰 주지 않는다 (IsoPlayer.updateRemotePlayer).
require "KnoxClock"
require "KnoxScorpia"
require "KnoxSlammer"
require "KnoxCultistThrow"
require "TimedActions/ISTimedActionQueue"
local C     = KnoxScorpia
local SLAM  = KnoxSlammer
local THROW = KnoxCultistThrow   -- 막히는 거리 계산(T.limit)만 쓴다
local LOG   = "[KnoxVariants][Scorpia] "

local M = {}

local VAR        = C.VAR_CAUGHT
local WARN_SND   = 450     -- 워닝 시작부터 돌리는 소리까지 (음원 0초 = 동작 0.45초)
local THROW_SND  = 180     -- 피어스 시작부터 던지는 소리까지 (음원은 0.15초에 터진다. 스파이크를 놓는 때는 0.333초)
local WAIT_MS    = 3000    -- 소유 클라의 피어스 알림을 이만큼 기다린다
local AIM_WAIT_MS = 300    -- 맞는 때가 됐는데 고정한 자리를 못 받았으면 이만큼 더 기다린다. 그래도 안 오면 쏘기 시작한 방향으로 판정한다
local LATE_MS    = 1200    -- 거두기를 시작하고 이만큼 안에 "맞았다"가 오면 끌기로 바꾼다
local LAG_MS     = 100     -- 풀려났다는 알림이 이보다 늦게 오면 그만큼 건너뛰지 않고 처음부터 튼다
local HIT_MS     = 400     -- 찔린 순간의 동작 길이
local LAUNCH_MS  = 800     -- 챔질에 떠서 날아오는 동작 길이 (클립에서는 0.72초에 맞는다)
local FALL_MS    = 1067    -- 마무리에 맞고 쓰러지는 동작 길이
local KNOCK_MS   = 1067    -- 중거리 공격에 맞고 쓰러지는 동작을 트는 시간 (클립은 1.6초)
local KNOCK_LAND = 0.44    -- 그 클립에서 등이 땅에 닿는 때 (0~1)
local LINGER_MS  = 1500    -- 다 쓰러진 뒤 bumped 를 벗어날 때까지 기다리는 한도
local UP_WAIT_MS = 400     -- 남의 플레이어는 그 사람 화면에서 일어나기를 이만큼 기다렸다가 일으킨다 (내 화면이 앞서 있으면 먼저 일어났다가 다시 눕는다)
local SLASH_SND  = 150     -- 베는 소리는 맞기 이만큼 전부터 낸다 (음원은 0.13초에 타격이 온다)
local RECOIL_SND = 150     -- 반동 버티기 시작부터 스파이크가 돌아와 감기는 소리까지 (음원은 0.19초에 촥 감긴다. 스파이크가 다 돌아오는 때는 0.36초)
local ENTER_MS   = 600     -- 이만큼 지나도 bumped 상태가 아니면 놓는다
local LOST_MS    = 2000    -- 스콜피아가 이만큼 업데이트되지 않으면 놓는다
local STUCK      = 1.2     -- 밀었는데도 이만큼 뒤처지면 충돌에 막힌 것으로 보고 그만 민다 (칸)
local SHOVE_MS   = 500     -- 풀려난 뒤 이 안에 대기 상태가 되면 바닐라 밀기를 한다
local FREE_SKIP  = 120     -- 끌던 자세에서 거두기로 넘어갈 때 건너뛰는 시간. 거두기 클립의 이 시각 자세가 끌기 자세와 이어진다
-- 거두기 클립의 토막 (ms): 버티기 / 감기(거리만큼 늘인다) / 일어서기
local R_HOLD, R_REEL = 220, 1120

local _caught = {}   -- [IsoPlayer] = 끌려오는 기록
local _after  = {}   -- [IsoPlayer] = { shoveBy, dx, dy }  풀려난 직후 밀기를 기다리는 중

local function name(p) return tostring(p:getUsername()) end
local function stateOf(p) return SLAM.normState(p:getCurrentActionContextStateName()) or "" end
local function clamp(v, a, b) return math.max(a, math.min(b, v)) end

local function dist2(x0, y0, x1, y1)
    local dx, dy = x1 - x0, y1 - y0
    return math.sqrt(dx * dx + dy * dy), dx, dy
end

local ABSORB = { retrieve = true, slash = true, recoil = true }
function M.absorbs(e) return ABSORB[e.phase] == true or e.freed ~= nil end

-- ── 소리 ────────────────────────────────────────────────────────────────────
-- 단계는 클라마다 따로 진행하므로 소리도 따로 낸다. playSound 는 다른 클라에 다시 방송하므로 playSoundImpl 만 쓴다
local function hush(z, e, what)
    local h = e.snd and e.snd[what]
    if h and h ~= 0 then z:getEmitter():stopSoundLocal(h) end
    if h then e.snd[what] = nil end
end

local function sound(z, e, what)
    hush(z, e, what)
    local h = z:getEmitter():playSoundImpl("KnoxScorpia_" .. what, nil)
    e.snd = e.snd or {}
    e.snd[what] = h
    print(LOG .. "sound " .. what .. " zid=" .. tostring(z:getOnlineID()) .. " ok=" .. tostring(h ~= nil and h ~= 0))
end

-- ── 끌려오는 플레이어 ───────────────────────────────────────────────────────
local function setClip(p, v, clip, t)
    p:setVariable("KnoxSting" .. clip .. "T", t)
    if v.clip ~= clip then
        v.clip = clip
        p:setVariable(VAR, clip)
    end
end

-- 내 플레이어를 하던 일에서 떼어 bumped 로 보낸다
local function enter(p, v)
    ISTimedActionQueue.clear(p)
    if p:isGrappling() then p:LetGoOfGrappled("Dropped") end
    if p:isAsleep() then p:forceAwake() end
    if p:isSittingOnFurniture() then PlayerSitOnFurnitureState.instance():abortSitting(p) end
    if p:isSitOnGround() then p:setSitOnGround(false) end
    v.from = stateOf(p)
    p:setDefaultState()   -- 어느 상태에서든 대기로 돌린 뒤 bumped 로 간다 (bumped 로 가는 길이 없는 상태가 많다)
    p:clearVariable("BumpFallType")
    p:setBumpFall(false)  -- 켠 채로 들어가면 걸려 넘어지는 소리가 난다. 들어간 다음 업데이트에 켠다
    p:setBumpDone(false)
    p:setBumpType("stagger")
    p:setIgnoreAimingInput(true)
    p:setIgnoreContextKey(true)
end

-- 스파이크에 꿰인다. v: mine = 내 플레이어, x0·y0 = 맞은 자리, dx·dy = 스콜피아 쪽 방향, cap = 끌려올 거리, dragAt = 끌기 시작,
--   fin = 마무리까지 간다, gap = 마무리 동안 더 날아올 거리
local function catch(p, z, v)
    _after[p] = nil
    _caught[p] = v
    v.t0, v.z, v.done, v.mx, v.my = KnoxClock.now(), z, 0, v.dx, v.dy
    v.pullMs = C.stingPullMs(v.cap)
    v.hit = C.slashHitMs(v.gap + C.SLASH_DIST)
    if v.mine then
        enter(p, v)
        p:playerVoiceSound("PainFromFallHigh")
    end
    local snd = p:getEmitter():playSoundImpl("KnoxScorpia_StingStab", nil)   -- 찔린 사람 자리에서 난다. 음원은 시작하자마자 타격이다
    p:setTargetAndCurrentDirection(v.dx, v.dy)
    setClip(p, v, "Hit", 0)
    print(LOG .. "sting caught player=" .. name(p) .. " zid=" .. tostring(z:getOnlineID()) .. " mine=" .. tostring(v.mine) .. " from=" .. tostring(v.from)
        .. string.format(" at=%.2f,%.2f dir=%.2f,%.2f cap=%.2f pull=%dms", v.x0, v.y0, v.dx, v.dy, v.cap, math.floor(v.pullMs)) .. " fin=" .. tostring(v.fin)
        .. " snd=" .. tostring(snd ~= nil and snd ~= 0))
end

-- 막아 둔 입력을 돌려준다 (내 플레이어)
local function unlock(p)
    p:setBannedAttacking(false)
    p:setIgnoreAimingInput(false)
    p:setIgnoreContextKey(false)
end

-- 풀려난다. shove = 바닐라 밀기를 하며 벗어난다
local function release(p, v, shove, why)
    _caught[p] = nil
    local now = KnoxClock.now()
    local ms = math.max(0, now - v.dragAt)
    p:setVariable(VAR, "")
    p:setHitReaction("")
    p:setBumpFall(false)
    if v.mine then
        p:setBumpDone(true)
        p:setBumpType("")
        p:setDefaultState()
        unlock(p)
        if shove then _after[p] = { shoveBy = now + SHOVE_MS, dx = v.dx, dy = v.dy } end
    end
    print(LOG .. "sting released player=" .. name(p) .. " why=" .. why .. " mine=" .. tostring(v.mine) .. " shove=" .. tostring(shove)
        .. string.format(" dragged=%.2f/%.2f after=%dms", v.done, v.cap, math.floor(ms)))
    return ms
end

-- 내 플레이어가 풀려난 것을 스콜피아 기록과 서버에 알린다
local function freeOwn(p, v, shove, why)
    local ms = release(p, v, shove, why)
    v.e.freed, v.e.shoved = ms, shove
    C.sendSting(p, "StingFree", { zid = v.z:getOnlineID(), ms = ms, why = shove and "shove" or why })
end

-- 이번 업데이트 몫을 옮긴다 (컬티스트의 날아가기와 같은 방법)
local function move(p, v, want)
    if want <= v.done or v.stuck then return end
    if v.mine then
        local ahead = (p:getX() - v.x0) * v.mx + (p:getY() - v.y0) * v.my
        if v.done - ahead > STUCK then
            v.stuck = true
            print(LOG .. "sting stopped by collision player=" .. name(p) .. string.format(" at=%.2f want=%.2f", ahead, want))
            return
        end
        local step = (want - v.done) / math.max(1 - p:getSlowFactor(), 0.2)
        p:moveUnmodded(v.mx * step, v.my * step)
    else
        local x, y = v.x0 + v.mx * want, v.y0 + v.my * want
        p:setX(x)
        p:setY(y)
        p:setLastX(x)
        p:setLastY(y)
        p:setCurrentSquareFromPosition()
    end
    v.done = want
end

-- 공중에서 뼈날에 맞았다: 뒤로 날아가기 시작한다. at = 맞은 시각
local function throwBack(p, v, at)
    local x, y = p:getX(), p:getY()
    local short = math.max(0, v.cap + v.gap - v.done)   -- 맞는 자리까지 덜 온 거리 (프레임 사이거나 가구에 걸림). 떨어지는 자리가 늘 같게 그만큼 덜 날린다
    local dist = math.max(0, C.SLASH_THROW - short)
    local lim, wall = THROW.limit(x, y, p:getZ(), -v.dx, -v.dy, dist)
    v.thrown, v.lim, v.short, v.inside = at, lim, short, true
    v.x0, v.y0, v.mx, v.my, v.done, v.stuck = x, y, -v.dx, -v.dy, 0, nil
    p:setBumpFallType("pushedFront")
    p:playerVoiceSound("PainFromFallLow")
    local dx, dy = x - v.z:getX(), y - v.z:getY()
    print(LOG .. "sting slashed player=" .. name(p) .. " zid=" .. tostring(v.z:getOnlineID()) .. " mine=" .. tostring(v.mine)
        .. string.format(" at=%.2f,%.2f dist=%.2f throw=%.2f/%.2f", x, y, math.sqrt(dx * dx + dy * dy), lim, dist)
        .. " wall=" .. tostring(wall))
    if v.mine then C.sendSting(p, "StingSlash", { zid = v.z:getOnlineID() }) end
end

-- 중거리 공격에 맞았다: 밀려나며 넘어진다. 그 뒤는 마무리에 맞은 사람과 같다 (stepThrown). (x, y) = 맞은 자리, (dx, dy) = 밀려나는 방향
function M.knock(p, zid, mine, x, y, dx, dy, dist)
    if _caught[p] then return end
    local now = KnoxClock.now()
    local lim, wall = THROW.limit(x, y, p:getZ(), dx, dy, dist)
    local v = { mine = mine, zid = zid, knock = true, t0 = now, dragAt = now, thrown = now, x0 = x, y0 = y, dx = -dx, dy = -dy, mx = dx, my = dy,
                cap = lim, lim = lim, short = 0, done = 0, dist = dist, inside = not mine }
    _after[p] = nil
    _caught[p] = v
    if mine then
        enter(p, v)
        p:setBumpFallType("pushedFront")
        p:playerVoiceSound("PainFromFallLow")
    end
    p:setTargetAndCurrentDirection(v.dx, v.dy)
    setClip(p, v, "Knock", 0)
    print(LOG .. "knocked player=" .. name(p) .. " zid=" .. tostring(zid) .. " mine=" .. tostring(mine) .. " from=" .. tostring(v.from)
        .. string.format(" at=%.2f,%.2f throw=%.2f/%.2f", x, y, lim, dist) .. " wall=" .. tostring(wall))
end

-- 맞고 날아가 쓰러지는 중. 스콜피아가 죽거나 멀어져도 끝까지 간다
local function stepThrown(p, v, now, st)
    if v.over then
        if not v.mine and now - v.over > UP_WAIT_MS then p:setVariable("BumpFallAnimFinished", true) end
        -- 일어나기로 넘어간 뒤에 클립 변수를 지운다 (먼저 지우면 바닐라 넘어짐 노드가 잠깐 나온다)
        if st ~= "bumped" or now - v.over > LINGER_MS then
            _caught[p] = nil
            p:setVariable(VAR, "")
            if v.mine then unlock(p) end
            print(LOG .. "sting down player=" .. name(p) .. " mine=" .. tostring(v.mine) .. " state=" .. st
                .. string.format(" thrown=%.2f/%.2f", v.done, v.lim))
        end
        return
    end
    if p:isDead() or (v.mine and p:isDeathDragDown()) then
        release(p, v, false, "dead while thrown")
        return
    end
    if v.mine then
        p:setBannedAttacking(true)
        if st == "bumped" then
            v.inside = true
            if not p:isBumpFall() then p:setBumpFall(true) end
        elseif v.inside or now - v.t0 > ENTER_MS then   -- 다른 것이 상태를 바꿨다
            if not v.inside then
                print(LOG .. "WARN knocked but never bumped player=" .. name(p) .. " state=" .. st)
                p:setBumpDone(true)
                p:setBumpType("")
            end
            v.over = now
            return
        end
    end
    local t = now - v.thrown
    local len = v.knock and KNOCK_MS or FALL_MS
    p:setTargetAndCurrentDirection(v.dx, v.dy)
    setClip(p, v, v.knock and "Knock" or "Fall", math.min(t / len, 0.999))
    move(p, v, math.min(v.lim, C.slashThrown(t) * (v.knock and v.dist / C.SLASH_THROW or 1) - v.short))
    if not v.landed and t >= (v.knock and KNOCK_LAND * KNOCK_MS or C.SLASH_THROW_MS) then
        v.landed = true
        p:setFallOnFront(false)
        p:setOnFloor(true)
        p:getEmitter():playSoundImpl("FallHeavy", nil)
    end
    if t >= len then
        if v.mine then p:setVariable("BumpFallAnimFinished", true) end
        v.over = now
    end
end

local function stepCaught(p, v)
    local now = KnoxClock.now()
    local st = stateOf(p)
    if v.thrown then
        stepThrown(p, v, now, st)
        return
    end
    if v.mine then
        local z, why = v.z, nil
        if p:isDead() or p:isDeathDragDown() then why = "dead"   -- isDeathDragDown: 물려 죽는 동작을 기다리는 중. 대기 상태로 돌아가야 나온다
        elseif z:isDead() then why = "scorpia dead"
        elseif now - (v.e.seen or now) > LOST_MS then why = "scorpia lost"
        elseif st ~= "bumped" and now - v.t0 > ENTER_MS then why = "left bumped state=" .. st end
        if why then
            freeOwn(p, v, false, why)
            return
        end
    elseif p:isDead() or v.z:isDead() then
        release(p, v, false, "remote dead")
        return
    end
    if st == "bumped" and not p:isBumpFall() then p:setBumpFall(true) end
    if v.mine then p:setBannedAttacking(true) end   -- 인벤토리 창이 닫히면서 풀어 놓는다 (ISInventoryPage)
    p:setTargetAndCurrentDirection(v.dx, v.dy)
    local x = now - v.dragAt
    if x < 0 then
        setClip(p, v, "Hit", clamp((now - v.t0) / HIT_MS, 0, 0.99))
        return
    end
    if x < v.pullMs then
        local len = C.CLIP_MS.StingPull
        setClip(p, v, "Dragged", math.min((x % len) / len, 0.99))
        move(p, v, math.min(v.cap, C.stingMoved(x)))
        if v.stuck then freeOwn(p, v, true, "stuck") end
        return
    end
    if not v.fin then
        if v.mine then freeOwn(p, v, true, "pulled all the way") else release(p, v, false, "remote pulled all the way") end
        return
    end
    -- 마무리: 떠서 날아온다
    local y = x - v.pullMs
    if y < v.hit then
        local out = C.SLASH_OUT_MS
        local c = y < out and y or out + (y - out) * C.SLASH_FLY_MS / (v.hit - out)   -- 가까이서 시작했으면 떠 있는 토막을 빨리 돌린다
        setClip(p, v, "Launch", c / LAUNCH_MS)
        move(p, v, v.cap + v.gap * C.slashFlown(y, v.hit))
        return
    end
    throwBack(p, v, v.dragAt + v.pullMs + v.hit)
    stepThrown(p, v, now, st)
end

-- 풀려난 직후: 대기 상태가 된 다음 업데이트에 바닐라 밀기를 한다 (IsoPlayer 가 밀기 키를 받았을 때와 같은 순서)
local function stepAfter(p, a)
    local st = stateOf(p)
    if p:isDead() or KnoxClock.now() > a.shoveBy then
        _after[p] = nil
        print(LOG .. "sting shove skipped player=" .. name(p) .. " state=" .. st)
    elseif st ~= "bumped" then
        _after[p] = nil
        p:setTargetAndCurrentDirection(a.dx, a.dy)
        p:setMeleeDelay(0)
        p:setDoShove(true)
        p:setDoGrapple(false)
        p:setIsAiming(false)
        p:AttemptAttack(0)
        print(LOG .. "sting shove off player=" .. name(p) .. " state=" .. st)
    end
end

Events.OnPlayerUpdate.Add(function(p)
    local v = _caught[p]
    if v and v.mine then
        stepCaught(p, v)
    elseif _after[p] then
        stepAfter(p, _after[p])
    end
end)

-- 남의 플레이어: 엔진이 OnPlayerUpdate 를 부르지 않는다
Events.OnTick.Add(function()
    local list = nil
    for p, v in pairs(_caught) do
        if not v.mine then
            list = list or {}
            list[#list + 1] = p
        end
    end
    if not list then return end
    for i = 1, #list do stepCaught(list[i], _caught[list[i]]) end
end)

-- 꿰여 있는 동안은 어떤 행동도 시작하지 못한다 (인벤토리·단축키·우클릭 메뉴가 전부 이 함수로 들어온다)
local function blocked(action)
    local p = action and action.character
    return p ~= nil and _caught[p] ~= nil and _caught[p].mine
end
local vanillaAdd, vanillaAddAfter = ISTimedActionQueue.add, ISTimedActionQueue.addAfter
ISTimedActionQueue.add = function(action)
    if blocked(action) then return end
    return vanillaAdd(action)
end
ISTimedActionQueue.addAfter = function(previousAction, action)
    if blocked(action) then return nil end
    return vanillaAddAfter(previousAction, action)
end

-- ── 맞았는지 ────────────────────────────────────────────────────────────────
--- 스파이크에 맞을 수 있는 사람인지. 반환: true 또는 false, 이유
-- down = true 면 누웠거나 일어나는 중이어도 맞는다 (넘어지는 중이면 안 맞는다)
local function canBeHit(p, z, down)
    if p:isDead() then return false, "dead" end
    if p:getVehicle() then return false, "in vehicle" end
    if p:isGhostMode() then return false, "ghost" end
    if p:isZombiesDontAttack() then return false, "zombies dont attack option" end   -- 어드민 패널. 바닐라 물기와 같이 쫓기만 한다
    if math.abs(p:getZ() - z:getZ()) > 0.3 then return false, "other floor" end
    if C.isCaught(p) then return false, "already caught" end
    local st = stateOf(p)
    if (p:isBumped() and p:isBumpFall()) or st == "knockeddown" then return false, "falling" end
    if not down and (p:isOnFloor() or st == "getup") then return false, "down" end
    if string.find(st, "climb", 1, true) then return false, "climbing" end
    -- 벽 앞에서 막힌 스파이크가 벽 바로 뒤에 붙어 선 사람까지 맞히지 않게 한다
    local d, dx, dy = dist2(z:getX(), z:getY(), p:getX(), p:getY())
    if d > 0.01 and C.spikeReach(z:getX(), z:getY(), z:getZ(), dx / d, dy / d, d) < d then return false, "wall" end
    return true, nil
end
M.canBeHit = canBeHit

-- 스콜피아 기록에 찔린 사람을 적는다
local function hook(e, p, cap, d, dx, dy, dragAt, fin)
    e.caught, e.cap, e.d, e.dx, e.dy, e.dragAt, e.fin = p, cap, d, dx, dy, dragAt, fin
    e.pullMs = C.stingPullMs(cap)
end

-- 겨눈 자리에 있는 내 플레이어를 찌른다. 이 클라의 플레이어만 판정한다
local function strike(z, e)
    local tx, ty = z:getX() + e.dx * e.d, z:getY() + e.dy * e.d
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p then
            local off = dist2(tx, ty, p:getX(), p:getY())
            local ok, why = canBeHit(p, z)
            if ok and off > C.STING_RADIUS then ok, why = false, "not there" end
            if ok or off < 4 then
                print(LOG .. "sting strike zid=" .. tostring(z:getOnlineID()) .. " player=" .. name(p) .. " result=" .. (ok and "hit" or why)
                    .. string.format(" aim=%.2f,%.2f off=%.2f", tx, ty, off))
            end
            if ok then
                local d, dx, dy = dist2(p:getX(), p:getY(), z:getX(), z:getY())
                d = math.max(d, 0.01)
                dx, dy = dx / d, dy / d
                -- 마무리까지 가려면 스콜피아 바로 앞까지 길이 트여 있어야 한다
                local near = d <= C.STING_MELEE
                -- 밀치고 벗어날 때 끌려오는 거리: 멀리서 맞았으면 다 끌려온다 (끝나는 자리는 챔질 칸 바깥). 가까운데 길이 막혔으면 챔질 칸 바깥에서 멈춘다
                local shoved = near and clamp(d - C.STING_CLOSE, 0, C.STING_DRAG) or C.STING_DRAG
                local need = near and math.max(0, d - C.SLASH_DIST) or shoved
                local cap, wall = need, nil
                if need > 0 then cap, wall = THROW.limit(p:getX(), p:getY(), p:getZ(), dx, dy, need) end
                if wall then print(LOG .. "sting drag path blocked at " .. tostring(wall) .. string.format(" free=%.2f/%.2f", cap, need)) end
                local fin = near and wall == nil
                cap = math.min(cap, fin and clamp(d - C.STING_YANK, 0, C.STING_DRAG) or shoved)
                hook(e, p, cap, d, -dx, -dy, e.t1 + C.CLIP_MS.StingPierce, fin)
                catch(p, z, { mine = true, e = e, x0 = p:getX(), y0 = p:getY(), dx = dx, dy = dy, cap = cap, dragAt = e.dragAt, fin = fin, gap = d - cap - C.SLASH_DIST })
                C.sendSting(p, "StingHit", { zid = z:getOnlineID(), x = p:getX(), y = p:getY(), dx = dx, dy = dy, d = d, cap = cap, fin = fin })
                return
            end
        end
    end
end

-- ── 진행 ────────────────────────────────────────────────────────────────────
--- 소유 클라: min ~ max 칸에 있고 지금 쓸 수 있는 표적과 거리. 없으면 nil, 이유(로그에 남길 만한 것만). down = true 면 누운 사람도 고른다
function M.targetOf(z, min, max, down)
    local t = z:getTarget()
    if not t or not instanceof(t, "IsoPlayer") or t:isDead() or t:getVehicle() then return nil end
    if math.floor(t:getZ()) ~= math.floor(z:getZ()) then return nil end
    local d, dx, dy = dist2(z:getX(), z:getY(), t:getX(), t:getY())
    if d < min or d > max then return nil end
    if t:isZombiesDontAttack() then return nil, "zombies dont attack option" end
    if C.isCaught(t) or (not down and t:isOnFloor()) then return nil, "target down or caught" end
    dx, dy = dx / d, dy / d
    if C.spikeReach(z:getX(), z:getY(), z:getZ(), dx, dy, d) < d then return nil, "wall in the way" end
    return t, d, dx, dy
end

-- skip = 콤보일 때 건너뛰는 워닝 앞부분 (ms). 콤보가 아니면 nil
function M.begin(e, skip)
    e.phase, e.seen, e.short = "warn", e.t0, skip ~= nil
    if skip then e.t0 = e.t0 - skip end
end

-- 피어스를 시작한다 (dx, dy) 쪽으로 d 칸
function M.fire(z, e, dx, dy, d)
    if e.short then hush(z, e, "StingWarn") end   -- 짧은 워닝에서는 돌리는 소리가 남는다
    e.phase, e.t1, e.dx, e.dy, e.d = "pierce", KnoxClock.now(), dx, dy, d
    print(LOG .. "sting pierce zid=" .. tostring(z:getOnlineID()) .. string.format(" dir=%.2f,%.2f d=%.2f", dx, dy, d))
end

-- 소유 클라: 표적이 지금 서 있는 자리. 반환: 방향 dx, dy, 벽에 막히기 전까지 닿는 거리, 표적까지 거리. 볼 수 없으면 nil, 이유
local function sight(z)
    local t = z:getTarget()
    if not t or not instanceof(t, "IsoPlayer") or t:isDead() then return nil, "no target" end
    if t:isZombiesDontAttack() then return nil, "zombies dont attack option" end
    if math.floor(t:getZ()) ~= math.floor(z:getZ()) then return nil, "target on other floor" end
    local d, dx, dy = dist2(z:getX(), z:getY(), t:getX(), t:getY())
    d = math.max(d, 0.01)
    dx, dy = dx / d, dy / d
    d = math.min(d, C.STING_MAX)
    return dx, dy, C.spikeReach(z:getX(), z:getY(), z:getZ(), dx, dy, d), d
end

-- 소유 클라: 워닝이 끝났다. 표적 쪽으로 쏘기 시작한다 (칠 자리는 C.STING_AIM_MS 에 고정한다). 반환: 쏘지 못하는 이유
local function aim(z, e)
    local dx, dy, reach = sight(z)
    if not dx then return dy end
    M.fire(z, e, dx, dy, reach)
    if isClient() then C.sendSting(getPlayer(), "StingPierce", { zid = z:getOnlineID(), dx = dx, dy = dy, d = reach }) end
    return nil
end

-- 소유 클라: 피어스 중 표적을 따라본다. final 이면 그 자리로 고정하고 알린다. 표적을 잃었으면 마지막으로 본 자리를 쓴다
local function track(z, e, final)
    local dx, dy, reach, d = sight(z)
    if dx then e.dx, e.dy, e.d = dx, dy, reach end
    if not final then return end
    e.locked = true
    if dx and reach < d then print(LOG .. "sting spike blocked zid=" .. tostring(z:getOnlineID()) .. string.format(" at %.1f of %.1f tiles", reach, d)) end
    print(LOG .. "sting aim zid=" .. tostring(z:getOnlineID()) .. string.format(" dir=%.2f,%.2f d=%.2f", e.dx, e.dy, e.d) .. (dx and "" or " (target lost: " .. tostring(dy) .. ")"))
    if isClient() then C.sendSting(getPlayer(), "StingAim", { zid = z:getOnlineID(), dx = e.dx, dy = e.dy, d = e.d }) end
end

-- 다른 클라: 소유 클라가 고정한 자리를 받았다
function M.onAim(z, e, a)
    local dx, dy, d = tonumber(a.dx), tonumber(a.dy), tonumber(a.d)
    if not e or e.phase ~= "pierce" or e.locked or not dx or not dy or not d then return end
    if e.struck then
        print(LOG .. "sting aim came after the strike zid=" .. tostring(z:getOnlineID()))
        return
    end
    e.locked, e.dx, e.dy, e.d = true, dx, dy, d
    print(LOG .. "sting aim zid=" .. tostring(z:getOnlineID()) .. string.format(" dir=%.2f,%.2f d=%.2f (from owner)", dx, dy, d))
end

-- 끝 단계로 넘어간다. at = 그 단계가 시작된 시각
local function last(z, e, phase, at)
    hush(z, e, "StingPull")
    e.phase, e.tr = phase, at
    print(LOG .. "sting " .. phase .. " zid=" .. tostring(z:getOnlineID()) .. string.format(" dist=%.2f", e.d))
end

-- 단계 시작 뒤 at ms 에 소리를 한 번 낸다
local function cue(z, e, el, at, what)
    e.cued = e.cued or {}
    if el < at or e.cued[what] then return end
    e.cued[what] = true
    sound(z, e, what)
end

function M.step(z, e, now, owner)
    e.seen = now
    if e.phase == "warn" then
        local el = now - e.t0
        if el >= WARN_SND and not e.warned then
            e.warned = true
            sound(z, e, "StingWarn")
        end
        if owner then
            local t = z:getTarget()
            if t then
                local d, dx, dy = dist2(z:getX(), z:getY(), t:getX(), t:getY())
                if d > 0.1 then e.dx, e.dy = dx / d, dy / d end
            end
        end
        if el < C.CLIP_MS.StingWarn then return "StingWarn", el / C.CLIP_MS.StingWarn, nil end
        if not owner then
            if el > C.CLIP_MS.StingWarn + WAIT_MS then return nil, "no pierce from owner" end
            return "StingWarn", 0.999, nil
        end
        local why = aim(z, e)
        if why then return nil, why end
    end
    if e.phase == "pierce" then
        local el = now - e.t1
        if el >= THROW_SND and not e.thrown then
            e.thrown = true
            sound(z, e, "StingThrow")
        end
        if owner and not e.locked then track(z, e, el >= C.STING_AIM_MS) end
        if el >= C.STING_HIT_MS and not e.struck and (e.locked or el >= C.STING_HIT_MS + AIM_WAIT_MS) then
            e.struck = true
            if not e.locked then print(LOG .. "sting no aim from owner, using pierce direction zid=" .. tostring(z:getOnlineID())) end
            if not e.caught then strike(z, e) end
        end
        if el < C.CLIP_MS.StingPierce then
            return "StingPierce", el / C.CLIP_MS.StingPierce, C.stingReach("StingPierce", e.d)
        end
        if e.caught then
            e.phase = "pull"
        else
            last(z, e, "retrieve", now)
        end
    end
    if e.phase == "pull" then
        local x = math.max(0, now - e.dragAt)
        if e.freed == nil and x < e.pullMs then
            local len = C.CLIP_MS.StingPull
            local n = math.floor(x / len)
            if n ~= e.pulls then
                e.pulls = n
                sound(z, e, "StingPull")
            end
            return "StingPull", math.min(x / len - n, 0.999), C.stingReach("StingPull", e.d - math.min(e.cap, C.stingMoved(x)))
        end
        local ms = e.freed or e.pullMs
        e.d = e.d - math.min(e.cap, C.stingMoved(ms))
        if e.freed ~= nil and not e.shoved then
            last(z, e, "retrieve", now - FREE_SKIP)
        else
            last(z, e, e.freed == nil and e.fin and "slash" or "recoil", math.max(e.dragAt + ms, now - LAG_MS))
        end
    end
    if e.phase == "slash" then
        local hit = C.slashHitMs(e.d)
        local el, len = now - e.tr, C.CLIP_MS.StingSlash
        local at = C.slashClipMs(el, hit)
        if at >= len then return nil, "done" end
        cue(z, e, el, 0, "StingYank")
        cue(z, e, el, hit - SLASH_SND, "StingSlash")
        return "StingSlash", at / len, C.stingReach("StingSlash", C.SLASH_DIST + (e.d - C.SLASH_DIST) * (1 - C.slashFlown(el, hit)))
    end
    if e.phase == "recoil" then
        local el, len = now - e.tr, C.CLIP_MS.StingRecoil
        if el >= len then return nil, "done" end
        cue(z, e, el, RECOIL_SND, "StingRecoil")
        return "StingRecoil", el / len, C.stingReach("StingRecoil", e.d)
    end
    -- 거두기: 감는 토막만 거리만큼 늘인다
    local el, len = now - e.tr, C.CLIP_MS.StingRetrieve
    local wind = 450 + 50 * e.d
    local t
    if el < R_HOLD then
        t = el
    elseif el < R_HOLD + wind then
        t = R_HOLD + (el - R_HOLD) / wind * (R_REEL - R_HOLD)
    else
        t = R_REEL + el - R_HOLD - wind
    end
    if t >= len then return nil, "done" end
    return "StingRetrieve", t / len, C.stingReach("StingRetrieve", e.d)
end

function M.ended(z, e, why, owner)
    if why ~= "done" then
        hush(z, e, "StingWarn")
        hush(z, e, "StingThrow")
        hush(z, e, "StingPull")
    end
    local p = e.caught
    local v = p and _caught[p]
    if v and v.e == e and not v.thrown then   -- 이미 베여 날아가는 중이면 끝까지 쓰러진다
        local ms = release(p, v, false, "scorpia " .. why)
        if v.mine then C.sendSting(p, "StingFree", { zid = z:getOnlineID(), ms = ms, why = "dropped" }) end
    end
    if owner and isClient() and why ~= "done" then
        C.sendSting(getPlayer(), "StingDrop", { zid = z:getOnlineID(), why = why })
    end
end

-- ── 서버 방송 (scorpia.lua 가 좀비와 기록을 찾아 부른다. 기록이 없으면 e = nil) ───────────────
local function findPlayer(pid)
    local p = getPlayerByOnlineID(pid)
    if p then return p end
    for i = 0, getNumActivePlayers() - 1 do
        local q = getSpecificPlayer(i)
        if q and q:getOnlineID() == pid then return q end
    end
    return nil
end

function M.onDrag(z, e, a)
    local p = findPlayer(tonumber(a.pid))
    if not p or p:isLocalPlayer() then return end   -- 내 플레이어는 맞은 순간 이미 시작했다
    local now = KnoxClock.now()
    local d, cap, dx, dy = tonumber(a.d), tonumber(a.cap), tonumber(a.dx), tonumber(a.dy)
    local at = now
    if e then
        if e.phase == "pierce" then
            at = e.t1 + C.CLIP_MS.StingPierce
        elseif e.phase == "retrieve" and e.freed == nil and now - e.tr < LATE_MS then
            e.phase = "pull"
        end
        hook(e, p, cap, d, -dx, -dy, at, a.fin == true)
    end
    catch(p, z, { mine = false, e = e or {}, x0 = tonumber(a.x), y0 = tonumber(a.y), dx = dx, dy = dy, cap = cap, dragAt = at, fin = a.fin == true, gap = d - cap - C.SLASH_DIST })
end

function M.onFree(z, e, a)
    local p = findPlayer(tonumber(a.pid))
    if not p or p:isLocalPlayer() then return end
    if e and e.caught == p and e.phase == "pull" then e.freed, e.shoved = tonumber(a.ms), a.why == "shove" end
    local v = _caught[p]
    if v and not v.thrown then release(p, v, false, "remote " .. tostring(a.why)) end
end

return M
