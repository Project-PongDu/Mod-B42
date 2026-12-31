-- 스콜피아 클라 로직 (B42). 규칙·클립·신호 설명은 shared/KnoxScorpia.lua 머리 주석.
--
--   M.update(z)      : variants.lua applyVariant 가 스콜피아마다 매 좀비 업데이트에 부른다 (모든 클라)
--                      스팅의 단계 진행과 찔린 플레이어는 scorpia_sting.lua, 중거리 공격의 자리 고정과 판정은 scorpia_mid.lua 가 맡고, 재생·고정·끊김은 여기서 다른 동작과 같이 다룬다
--   M.onShove(z, attacker, crit) : 밀쳤다. crit = 넘어짐 판정이었다 (variants.lua 가 판정을 끈 뒤 때린 사람의 클라에서 부른다)
--   M.clearVars(z)   : 다른 종류로 (재)초기화될 때 남은 변수를 지운다
--
-- 넘어짐을 막는 순서
--   1) 밀치기: 때린 사람의 클라가 엔진 판정 전에 크리티컬을 끄고 그 자리에서 버티기나 반격을 튼다. 다른 클라는 서버 방송(Play)을 받는다.
--   2) 무기 크리티컬: 맞은 뒤 첫 업데이트에서 knockedDown 을 지우고 버티기를 튼다. 엔진의 상태 전이는 그 뒤에 온다
--      (IsoZombie.update: OnZombieUpdate -> super.update -> postupdate 의 ActionContext.update).
--   3) 때린 프레임에 전이가 먼저 일어나 이미 넘어지는 상태로 들어갔으면 setDefaultState() 로 대기 상태로 되돌린다.
--   4) 차: vehicleCollision 상태는 한 프레임만 머문다. 거기서 knockedDown 을 끄고 staggerBack 을 켜면
--      vehicleCollision-staggerback 으로 가고, 그 상태 폴더에 버티기 노드가 있다.
require "KnoxClock"
require "KnoxScorpia"
require "KnoxSlammer"
require "KnoxRumbler"
local sting = require("KnoxVariants/scorpia_sting")
local mid   = require("KnoxVariants/scorpia_mid")
local C    = KnoxScorpia
local SLAM = KnoxSlammer
local RUMB = KnoxRumbler   -- staggerPlayer 는 KnoxVariants/rumbler.lua 가 채운다
local LOG  = "[KnoxVariants][Scorpia] "

local M = {}

-- 동작 시작 뒤 at ms 에 한 번 나는 소리. ahead = 그 동작을 시작한 자리에서 앞으로 이만큼 떨어진 곳에서 난다 (칸. "aim" 이면 겨눈 자리. 없으면 스콜피아 몸에서 난다)
-- 동작은 클라마다 따로 재생하므로 소리도 따로 낸다. playSound 는 다른 클라에 다시 방송하므로 playSoundImpl 만 쓴다
local STRIDE_CUES = {
    { at = 270, name = "StridePlant", ahead = 8.3 },   -- 스파이크가 땅에 박히는 때 0.305초
    { at = 450, name = "StrideSwing" },                -- 몸이 떠서 가장 빨라지는 때 0.76초
}
local CUES = {
    StrideL = STRIDE_CUES, StrideR = STRIDE_CUES,
    BraceCounter = { { at = 420, name = "Counter" } },   -- 음원은 0.12초에 가장 크다. 뼈날을 다 뻗는 때 C.COUNTER_HIT_MS
    -- 스팅 음원을 같이 쓴다: StingRecoil 은 0.19초에 촥 감기고, StingThrow 는 0.15초에 터진다
    Lash = { { at = 120, name = "StingRecoil" }, { at = 980, name = "StingThrow" } },
    Slam = { { at = 980, name = "StingThrow" }, { at = 1320, name = "StridePlant", ahead = "aim" }, { at = 2290, name = "StingRecoil" } },
}

local _seq   = {}   -- [키] = { z, clip, t0, dx, dy, held, goal }  재생 중인 동작 (스팅은 단계마다 clip 이 바뀐다)
local _ready = {}   -- [키] = 스트라이드를 다시 쓸 수 있는 시각
local _next  = {}   -- [키] = 다음 스트라이드 판단 시각
local _stingReady = {}   -- [키] = 스팅을 다시 쓸 수 있는 시각
local _stingNext  = {}   -- [키] = 다음 스팅 판단 시각
local _midReady = {}     -- [키] = 중거리 공격을 다시 쓸 수 있는 시각
local _midNext  = {}     -- [키] = 다음 중거리 공격 판단 시각
local _combo = {}        -- [키] = { p, untilMs }  중거리 공격에 맞힌 사람. 이 안에 그 사람에게 쓰는 스팅은 워닝이 짧다
local _foot  = {}   -- [키] = 다음에 딛고 시작할 발 ("L" / "R")
local _fall  = {}   -- [키] = "car" | "crawler"  넘어지게 두기로 한 이유. 다시 일어서거나 기기 시작하면 지운다
local _bumpAt = {}  -- [키] = 동작 없이 bumped 상태에 있기 시작한 시각 (갇힘 감지)
local BUMP_STUCK_MS = 3000   -- 바닐라 어깨빵 클립보다 길게. 이만큼 지나도 bumped 면 갇힌 것으로 본다
local _skip  = { sting = {}, mid = {}, stride = {} }   -- [동작][키] = 마지막으로 남긴 "안 씀" 이유 (로그 반복 방지)

local function zkey(z)
    if isClient() or isServer() then return z:getOnlineID() end
    return z
end

local function isOwner(z)
    if isClient() then return not z:isRemoteZombie() end
    return true
end

local function stateOf(z)
    return SLAM.normState(z:getCurrentActionContextStateName()) or ""
end

local function starts(s, p)
    return string.sub(s, 1, #p) == p
end

-- 넘어지는 중인 상태 (이름은 normState 가 소문자로 바꾼 것). onground·getup 은 넣지 않는다: 이미 누운 뒤라 바닐라가 일으킨다
local function isFallState(st)
    return starts(st, "falldown") or starts(st, "staggerback-knockeddown") or starts(st, "knockeddown-")
        or starts(st, "hitreaction-shothead") or string.sub(st, -8) == "-ragdoll"
end

local STAGGER = { staggerback = true, hitreaction = true, ["hitreaction-hit"] = true, bumped = true }
-- 이동을 고정해도 되는 상태
local HOLD = { walktoward = true, lunge = true, idle = true, ["face-target"] = true, pathfind = true,
               attack = true, thump = true, turnalerted = true }

local function tell(z, clip, dx, dy)
    if not isClient() then return end
    sendClientCommand(getPlayer(), C.NET, "Start", { zid = z:getOnlineID(), clip = clip, dx = dx, dy = dy })
end

local function facing(z)
    local v = z:getForwardDirection()
    return v:getX(), v:getY()
end

-- ── 소리 ────────────────────────────────────────────────────────────────────
local function cues(z, e, el)
    local list = CUES[e.clip]
    if not list then return end
    local n = (e.cue or 0) + 1
    while list[n] and el >= list[n].at do
        local q = list[n]
        local h
        if q.ahead then
            local far = q.ahead == "aim" and e.d or q.ahead
            h = getWorld():getFreeEmitter(e.x + e.dx * far, e.y + e.dy * far, z:getZ()):playSoundImpl("KnoxScorpia_" .. q.name, false, nil)
        else
            h = z:getEmitter():playSoundImpl("KnoxScorpia_" .. q.name, nil)
            e.snd = h
        end
        print(LOG .. "sound " .. q.name .. " zid=" .. tostring(z:getOnlineID()) .. " ok=" .. tostring(h ~= nil and h ~= 0))
        e.cue = n
        n = n + 1
    end
end

-- ── 재생 ────────────────────────────────────────────────────────────────────
local function finish(k, e, why)
    _seq[k] = nil
    local z = e.z
    z:setVariable(C.VAR_ANIM, "")
    if why ~= "done" and e.snd and e.snd ~= 0 and CUES[e.clip] then z:getEmitter():stopSoundLocal(e.snd) end
    if C.isStride(e.clip) then _ready[k] = KnoxClock.now() + C.STRIDE_COOLDOWN_MS end
    if C.isMid(e.clip) then
        if not e.wall then _midReady[k] = KnoxClock.now() + C.MID_COOLDOWN_MS end
        if e.victim and why == "done" then _combo[k] = { p = e.victim, untilMs = KnoxClock.now() + C.COMBO_MS } end
    end
    if C.isSting(e.clip) then
        _stingReady[k] = KnoxClock.now() + C.STING_COOLDOWN_MS
        sting.ended(z, e, why, isOwner(z))
    end
    -- 하나씩 부수므로 남은 장애물을 바로 또 치게 한다. 엔진은 thump 상태를 떠나면 200프레임 동안 다시 못 두드리게 한다 (ThumpState.exit)
    if e.wall and why == "done" then z:setThumpTimer(0) end
    local how = "-"
    if e.held and not z:isDead() and not z:isOnFloor() and not z:isKnockedDown() then
        local g = e.goal
        if z:getTarget() == nil and g then
            -- 소리를 쫓던 중: 고정하면서 지워진 길을 다시 잡는다
            z:pathToSound(g.x, g.y, g.z)
            z:changeState(WalkTowardState.instance())
            how = "sound"
        else
            local raw, h = SLAM.resumeVanilla(z)
            how = tostring(raw) .. " -> " .. tostring(h)
        end
    end
    print(LOG .. "end zid=" .. tostring(z:getOnlineID()) .. " clip=" .. e.clip .. " why=" .. tostring(why)
        .. string.format(" moved=%.2f", math.sqrt((z:getX() - e.x) ^ 2 + (z:getY() - e.y) ^ 2))
        .. " held=" .. tostring(e.held) .. " resume=" .. how)
end

local function play(z, k, clip, dx, dy, why)
    local e = _seq[k]
    if e then finish(k, e, "replaced by " .. clip) end
    _seq[k] = { z = z, clip = clip, t0 = KnoxClock.now(), dx = dx, dy = dy, held = false, x = z:getX(), y = z:getY() }
    z:setVariable(C.progressVar(clip), 0)
    z:setVariable(C.VAR_REACH_Y, 0)
    z:setVariable(C.VAR_ANIM, clip)
    print(LOG .. "play zid=" .. tostring(z:getOnlineID()) .. " clip=" .. clip .. " why=" .. tostring(why)
        .. " owner=" .. tostring(isOwner(z)) .. " state=" .. stateOf(z)
        .. string.format(" at=%.2f,%.2f dir=%.2f,%.2f", z:getX(), z:getY(), dx, dy))
    return _seq[k]
end

-- 맞아도 비틀거리지 않는 동작 중인지 (버티기, 반격, 스팅의 거두기·마무리·반동 버티기)
local function bracing(k)
    local e = _seq[k]
    if e == nil or C.isStride(e.clip) or C.isMid(e.clip) then return false end
    return not C.isSting(e.clip) or sting.absorbs(e)
end

local function brace(z, k, behind, why)
    local clip = behind and "BraceFront" or "BraceBack"
    local dx, dy = facing(z)
    play(z, k, clip, dx, dy, why)
    return clip, dx, dy
end

-- ── 넘어짐 막기 ─────────────────────────────────────────────────────────────
-- 맞은 반응을 지운다. 이미 비틀거리거나 넘어지는 상태로 들어갔으면 대기 상태로 되돌린다
local function clearHit(z, st)
    z:setKnockedDown(false)
    z:setStaggerBack(false)
    z:setHitReaction("")
    if isFallState(st) then
        if z:isRagdollFall() or z:usePhysicHitReaction() or string.sub(st, -8) == "-ragdoll" then
            z:setRagdollFall(false)
            z:setUsePhysicHitReaction(false)
            z:releaseRagdollController()
        end
        z:setOnFloor(false)
        z:setFallOnFront(false)
        z:setDefaultState()
    elseif st == "bumped" then
        z:setBumpType("")
        z:setBumpDone(true)
        SLAM.finishBump(z)
    elseif STAGGER[st] then
        z:setStateEventDelayTimer(0)
        z:reportEvent("ActiveAnimFinishing")
    end
end

-- 차에 치인 상태. 반환: true 면 이번 업데이트는 여기서 끝
local function carHit(z, k, st)
    if st == "vehiclecollision" then
        local speed = z:getHitForce() / C.CAR_FORCE_SCALE
        if speed >= C.CAR_FALL_SPEED then
            _fall[k] = "car"
            if _seq[k] then finish(k, _seq[k], "hit by fast car") end
            print(LOG .. "car knocks down zid=" .. tostring(z:getOnlineID()) .. string.format(" speed=%.1f m/s", speed)
                .. " knockedDown=" .. tostring(z:isKnockedDown()))
            return true
        end
        z:setKnockedDown(false)
        z:setStaggerBack(true)
        if not bracing(k) then
            local clip, dx, dy = brace(z, k, z:isHitFromBehind(), string.format("car %.1f m/s", speed))
            if isOwner(z) then tell(z, clip, dx, dy) end
        end
        return false
    end
    -- vehicleCollision-staggerback: 버티는 동안 머문다 (타이머가 다하면 idle 로 나간다)
    z:setKnockedDown(false)
    if bracing(k) then z:setStateEventDelayTimer(5) end
    return false
end

-- 반환: true 면 넘어지는 중이거나 기어가는 중이라 스콜피아 동작을 하지 않는다
local function guardFall(z, k, st)
    if z:isCrawling() then
        if _seq[k] then finish(k, _seq[k], "crawling") end
        _fall[k] = nil
        return true
    end
    if _fall[k] then
        local down = z:isOnFloor() or z:isKnockedDown() or z:isBecomeCrawler() or isFallState(st)
            or starts(st, "vehiclecollision") or starts(st, "getup") or starts(st, "onground") or starts(st, "hitreaction")
        if down then return true end
        print(LOG .. "standing again zid=" .. tostring(z:getOnlineID()) .. " after=" .. tostring(_fall[k]))
        _fall[k] = nil
    end
    -- 다리를 못 쓰게 됐다: 바닐라는 누워 있을 때만 기는 좀비로 바꾸므로 이때만 진짜로 넘어뜨린다
    if z:isBecomeCrawler() then
        if _seq[k] then finish(k, _seq[k], "legs broken") end
        _fall[k] = "crawler"
        if isOwner(z) and not z:isOnFloor() and not isFallState(st) then z:knockDown(z:isHitFromBehind()) end
        print(LOG .. "legs broken, falls to crawl zid=" .. tostring(z:getOnlineID()) .. " state=" .. st
            .. " owner=" .. tostring(isOwner(z)))
        return true
    end
    if starts(st, "vehiclecollision") then return carHit(z, k, st) end
    if z:usePhysicHitReaction() and not isFallState(st) then z:setUsePhysicHitReaction(false) end   -- SP 총상 래그돌
    local falling = isFallState(st)
    if (falling or z:isKnockedDown()) and not (z:isOnFloor() and not falling) then
        local behind = z:isHitFromBehind()
        local started = not bracing(k)
        clearHit(z, st)
        if started then
            local clip, dx, dy = brace(z, k, behind, falling and ("already in " .. st) or "knockdown")
            if isOwner(z) then tell(z, clip, dx, dy) end
        end
    elseif bracing(k) and (STAGGER[st] or z:isStaggerBack() or z:getHitReaction() ~= "") then
        clearHit(z, st)   -- 버티는 동안은 피해만 받는다
    end
    return false
end

-- ── 매 업데이트 ─────────────────────────────────────────────────────────────
-- 뼈날을 다 뻗은 순간 이 플레이어에게 닿는지. along = 찌르는 방향으로 떨어진 거리, side = 찌르는 선에서 옆으로 벗어난 거리
local function stabReaches(z, p, along, side)
    if p:isDead() then return false, "dead" end
    if p:getVehicle() then return false, "in vehicle" end
    if p:isGhostMode() then return false, "ghost" end
    if p:isZombiesDontAttack() then return false, "zombies dont attack option" end
    if along <= 0 or along > C.COUNTER_REACH or side > C.COUNTER_HALF_WIDTH then return false, "out of reach" end
    local a, b = z:getCurrentSquare(), p:getCurrentSquare()
    if not a or not b then return false, "no square" end
    if a ~= b and a:isBlockedTo(b) then return false, "wall" end
    return true, "hit"
end

-- 이 클라의 플레이어만 판정한다. 맞았으면 바로 비틀거리게 하고 피해는 서버에 맡긴다
local function stab(z, e)
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p and math.abs(p:getZ() - z:getZ()) <= 0.3 then
            local x, y = p:getX() - z:getX(), p:getY() - z:getY()
            if x * x + y * y <= 9 then
                local along, side = x * e.dx + y * e.dy, math.abs(x * e.dy - y * e.dx)
                local hit, why = stabReaches(z, p, along, side)
                local pose = hit and RUMB.staggerPlayer(p, z) or "-"
                print(LOG .. "counter stab zid=" .. tostring(z:getOnlineID()) .. " player=" .. tostring(p:getUsername())
                    .. " result=" .. why .. string.format(" along=%.2f side=%.2f", along, side) .. " pose=" .. pose)
                if hit then C.sendStab(p, z) end
            end
        end
    end
end

local function tick(z, k)
    local e = _seq[k]
    if not e then return end
    e.z = z
    local t
    if C.isSting(e.clip) then
        local clip, reach, low
        clip, t, reach, low = sting.step(z, e, KnoxClock.now(), isOwner(z))
        if not clip then
            finish(k, e, t)
            return
        end
        e.clip = clip
        if reach then
            z:setVariable(C.VAR_REACH, reach)
            z:setVariable(C.VAR_REACH_Y, low)
        end
    else
        local len = C.CLIP_MS[e.clip]
        local el = KnoxClock.now() - e.t0
        if el >= len then
            z:setVariable(C.progressVar(e.clip), 1)
            finish(k, e, "done")
            return
        end
        cues(z, e, el)
        if e.clip == "BraceCounter" and el >= C.COUNTER_HIT_MS and not e.stabbed then
            e.stabbed = true
            stab(z, e)
        end
        if C.isMid(e.clip) then
            z:setVariable(C.VAR_REACH, mid.step(z, e, el, isOwner(z)))
            -- 콤보: 맞혔고 바로 스팅을 쓸 수 있으면 남은 동작을 끊는다. 같은 업데이트에 thinkSting 이 이어 받는다
            if e.victim and isOwner(z) and el >= C.MID_HIT_MS + C.COMBO_CUT_MS and KnoxClock.now() >= (_stingReady[k] or 0)
                and sting.targetOf(z, C.STING_MIN, C.STING_MAX, e.victim, true) then
                _stingNext[k] = nil
                finish(k, e, "done")
                print(LOG .. "combo into sting zid=" .. tostring(z:getOnlineID()) .. " player=" .. tostring(e.victim:getUsername()))
                return
            end
        end
        t = el / len
    end
    -- 애니 변수는 다른 코드나 좀비 재로드로 지워질 수 있어 계속 세운다
    z:setVariable(C.progressVar(e.clip), t)
    if z:getVariableString(C.VAR_ANIM) ~= e.clip then z:setVariable(C.VAR_ANIM, e.clip) end
    local st = stateOf(z)
    if not bracing(k) then
        if st == "bumped" or z:isBumped() then
            if st == "bumped" and not e.bumped then
                e.bumped = true
                print(LOG .. "bump suppressed zid=" .. tostring(z:getOnlineID()) .. " clip=" .. e.clip)
            end
            clearHit(z, "bumped")   -- 어깨빵으로는 끊기지 않는다
        elseif not HOLD[st] then
            finish(k, e, "interrupted state=" .. st)
            return
        end
    end
    -- 몸을 바로 그 방향으로 돌린다. setForwardDirection 만 쓰면 그려지는 몸은 천천히 따라 돌아서, 표적이 움직인 뒤에는
    -- 스파이크가 판정 자리(e.dx, e.dy 로 계산)와 다른 곳에 그려진다 (12-30 인게임: 7.7칸에서 약 2칸 어긋남).
    -- 판정은 맞는 사람의 클라가 하므로 남의 소유 좀비도 이 화면에서 같은 방향으로 그린다
    local dirOk = e.dx ~= nil and e.dy ~= nil and e.dx * e.dx + e.dy * e.dy > 0.01
    if not isOwner(z) then
        e.held = false   -- 남의 소유 좀비는 고정하지 못한다 (모션만 보인다)
        if dirOk then z:setTargetAndCurrentDirection(e.dx, e.dy) end
        return
    end
    if HOLD[st] and SLAM.holdAI(z) then e.held = true end
    if dirOk then z:setTargetAndCurrentDirection(e.dx, e.dy) end
end

-- 어그로가 끌려 가는 곳. 표적이 있으면 표적, 없으면 소리가 난 자리. 반환: x, y, z, 이유
local function goalOf(z, st)
    local t = z:getTarget()
    if t then return t:getX(), t:getY(), t:getZ(), "target" end
    local pfb = z:getPathFindBehavior2()
    if pfb and pfb:isGoalSound() then return pfb:getTargetX(), pfb:getTargetY(), pfb:getTargetZ(), "sound" end
    return nil
end

local function skip(z, k, what, why)
    if _skip[what][k] == why then return end
    _skip[what][k] = why
    print(LOG .. (what == "mid" and "lash/slam" or what) .. " not used zid=" .. tostring(z:getOnlineID()) .. " why=" .. why)
end

local CHASE = { walktoward = true, pathfind = true, lunge = true }

-- 스팅을 쓸지 (소유 클라). 반환: true 면 시작했다
local function thinkSting(z, k)
    if _seq[k] or not isOwner(z) then return false end
    local now = KnoxClock.now()
    if now < (_stingNext[k] or 0) or now < (_stingReady[k] or 0) then return false end
    _stingNext[k] = now + C.STING_CHECK_MS
    local c, st = _combo[k], stateOf(z)
    if c and now > c.untilMs then _combo[k], c = nil, nil end
    -- 콤보면 방금 맞힌 사람이 넘어지는 중이거나 엔진이 표적에서 뺐어도 그 사람에게 쓴다
    if not CHASE[st] and not (c and HOLD[st]) then return false end
    -- 워닝은 콤보여도 줄이지 않는다 (12-30 사용자). 서 있을지 누워 있을지는 스파이크를 놓는 순간에 보고 클립을 고른다
    local t, d, dx, dy
    local combo = false
    if c then
        t, d, dx, dy = sting.targetOf(z, C.STING_MIN, C.STING_MAX, c.p, true)
        combo = t ~= nil
    end
    if not t then
        if not CHASE[st] then return false end
        t, d, dx, dy = sting.targetOf(z, C.STING_MIN, C.STING_MAX, nil, true)
    end
    if not t then
        if d then skip(z, k, "sting", d) end
        return false
    end
    -- 중거리 공격이 닿는 거리. 그쪽을 쓸 수 있으면 스팅을 아낀다. 담장이나 닫힌 창문 너머면 중거리 공격은 막히므로 스팅을 쓴다
    if d <= C.MID_MAX and now >= (_midReady[k] or 0) and C.spikeReach(z:getX(), z:getY(), z:getZ(), dx, dy, d) >= d then return false end
    _skip.sting[k] = nil
    _combo[k] = nil
    sting.begin(play(z, k, "StingWarn", dx, dy, string.format("target %.1f tiles away", d) .. (combo and " combo" or "")), nil, t)
    if isClient() then C.sendSting(getPlayer(), "StingWarn", { zid = z:getOnlineID() }) end
    return true
end

-- 중거리 공격을 쓸지 (소유 클라). 반환: true 면 시작했다
local function thinkMid(z, k)
    if _seq[k] or not isOwner(z) then return false end
    local now = KnoxClock.now()
    if now < (_midNext[k] or 0) or now < (_midReady[k] or 0) then return false end
    _midNext[k] = now + C.MID_CHECK_MS
    if not CHASE[stateOf(z)] then return false end
    local t, d, dx, dy = sting.targetOf(z, C.MID_MIN, C.MID_MAX)
    local why = d
    if t then
        local ok, no = sting.canBeHit(t, z)
        if not ok then t, why = nil, no end
    end
    if not t then
        if why then skip(z, k, "mid", why) end
        return false
    end
    _skip.mid[k] = nil
    local e = play(z, k, C.MID_CLIPS[ZombRand(#C.MID_CLIPS) + 1], dx, dy, string.format("target %.2f tiles away", d))
    e.d = d
    tell(z, e.clip, dx, dy)
    return true
end

-- 두드리기(thump) 대신 내려찍기 (소유 클라, 12-31 사용자 결정). 표적이 없어도 쓴다. 반환: 시작했으면 true
-- 노드가 thump 상태 폴더에도 있어 바닐라 두드리는 동작과 그 타격(ThumpFrame)은 나오지 않는다. 부수는 것은 서버가 한다 (C.sendWall)
local function thinkWall(z, k)
    if _seq[k] or not isOwner(z) then return false end
    local st = stateOf(z)
    if st ~= "thump" then return false end
    local gx, gy, gz, what = goalOf(z, st)
    local dx, dy = facing(z)
    local e = play(z, k, "Slam", dx, dy, "thump replaced, goal=" .. tostring(what))
    e.wall, e.d = true, C.MID_NEAR
    if what == "sound" then e.goal = { x = math.floor(gx), y = math.floor(gy), z = math.floor(gz) } end
    tell(z, e.clip, dx, dy)
    return true
end

-- 스트라이드를 쓸지 (소유 클라)
local function thinkStride(z, k)
    if _seq[k] or not isOwner(z) then return end
    local t = KnoxClock.now()
    if t < (_next[k] or 0) or t < (_ready[k] or 0) then return end
    _next[k] = t + C.STRIDE_CHECK_MS
    local st = stateOf(z)
    if not CHASE[st] then return end
    local gx, gy, gz, what = goalOf(z, st)
    if not gx or math.floor(gz) ~= math.floor(z:getZ()) then return end
    local dx, dy = gx - z:getX(), gy - z:getY()
    local d = math.sqrt(dx * dx + dy * dy)
    if d < C.STRIDE_MIN_GOAL then return end
    dx, dy = dx / d, dy / d
    local fx, fy = facing(z)
    if fx * dx + fy * dy < C.STRIDE_FACE_DOT then return end   -- 돌아서는 중이거나 장애물을 돌아가는 중
    local ok, why, at = C.strideClear(z, dx, dy)
    if not ok then
        skip(z, k, "stride", tostring(why) .. string.format(" %.0f tiles ahead", at or 0))
        return
    end
    _skip.stride[k] = nil
    local foot = _foot[k] or "L"
    _foot[k] = foot == "L" and "R" or "L"
    local e = play(z, k, "Stride" .. foot, dx, dy, string.format("%s %.1f tiles away", what, d))
    if what == "sound" then e.goal = { x = math.floor(gx), y = math.floor(gy), z = math.floor(gz) } end
    tell(z, e.clip, dx, dy)
end

-- 담장·창문을 넘다가 걸려 넘어지지 않는다 (트레이서와 같은 방법. "falling" 은 반대편에 바닥이 없는 낙하라 그대로 둔다)
local function climbSafe(z)
    local s = z:getCurrentState()
    if s == ClimbOverFenceState.instance() then
        if not z:isVariable("ClimbFenceOutcome", "falling") then z:setVariable("ClimbFenceOutcome", "success") end
    elseif s == ClimbThroughWindowState.instance() then
        if not z:isVariable("ClimbWindowOutcome", "falling") then z:setVariable("ClimbWindowOutcome", "success") end
    end
end

-- 동작이 없는데 bumped 에 오래 머물면 풀어 준다
local function watchBump(z, k)
    if _seq[k] or stateOf(z) ~= "bumped" then
        _bumpAt[k] = nil
        return
    end
    local now = KnoxClock.now()
    if not _bumpAt[k] then
        _bumpAt[k] = now
    elseif now - _bumpAt[k] > BUMP_STUCK_MS then
        print(LOG .. "WARN stuck in bumped, released zid=" .. tostring(z:getOnlineID()) .. " ms=" .. tostring(now - _bumpAt[k])
            .. " bumpType=" .. tostring(z:getVariableString("BumpType")) .. " target=" .. tostring(z:getTarget() ~= nil)
            .. " owner=" .. tostring(isOwner(z)))
        _bumpAt[k] = nil
        clearHit(z, "bumped")
    end
end

function M.update(z)
    if z:isDead() then return end
    local k = zkey(z)
    if guardFall(z, k, stateOf(z)) then return end
    climbSafe(z)
    if isOwner(z) then sting.watch(z) end
    tick(z, k)
    watchBump(z, k)
    if not thinkSting(z, k) and not thinkMid(z, k) and not thinkWall(z, k) then thinkStride(z, k) end
end

function M.onShove(z, attacker, crit)
    local k = zkey(z)
    if z:isDead() or z:isOnFloor() or z:isCrawling() or z:isBecomeCrawler() or _fall[k] or bracing(k) then return end
    local dx, dy = attacker:getX() - z:getX(), attacker:getY() - z:getY()
    local d = math.sqrt(dx * dx + dy * dy)
    local fx, fy = facing(z)
    local clip
    -- "좀비가 공격하지 않음"을 켠 사람에게는 반격하지 않는다 (강한 밀치기를 버티는 동작은 그대로)
    if d > 0.05 and (fx * dx + fy * dy) / d >= C.COUNTER_FRONT_DOT and not attacker:isZombiesDontAttack() then
        clip, dx, dy = "BraceCounter", dx / d, dy / d
        play(z, k, clip, dx, dy, "front shove crit=" .. tostring(crit))
    elseif crit then
        clip, dx, dy = brace(z, k, attacker:isBehind(z), "shove")
    else
        return   -- 옆이나 뒤에서 약하게 밀림: 바닐라 비틀거림
    end
    tell(z, clip, dx, dy)
end

function M.clearVars(z)
    z:setVariable(C.VAR_ANIM, "")
end

Events.OnZombieDead.Add(function(z)
    local k = zkey(z)
    if _seq[k] then
        z:setVariable(C.VAR_ANIM, "")   -- 동작 도중 죽었다: 바닐라 쓰러지는 동작이 나오게
        print(LOG .. "dropped (dead) zid=" .. tostring(z:getOnlineID()) .. " clip=" .. _seq[k].clip)
        if C.isSting(_seq[k].clip) then sting.ended(z, _seq[k], "dead", isOwner(z)) end
    end
    _seq[k], _ready[k], _next[k], _foot[k], _fall[k], _skip.stride[k] = nil, nil, nil, nil, nil, nil
    _stingReady[k], _stingNext[k], _skip.sting[k] = nil, nil, nil
    _midReady[k], _midNext[k], _skip.mid[k], _combo[k] = nil, nil, nil, nil
    _bumpAt[k] = nil
    if z:getVariableBoolean(C.VAR_KIND) then z:setVariable(C.VAR_KIND, false) end
end)

-- ── 서버 방송 ───────────────────────────────────────────────────────────────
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

local function onPlay(args)
    local zid, clip = tonumber(args["zid"]), tostring(args["clip"])
    local dx, dy = tonumber(args["dx"]), tonumber(args["dy"])
    local z = zid and findZombie(zid)
    if not z or z:isDead() or not C.CLIP_MS[clip] or C.isSting(clip) or not dx or not dy then return end   -- 이 클라에는 없는 좀비
    local k = zkey(z)
    local cur = _seq[k]
    if cur and (cur.clip == clip or bracing(k)) then return end                 -- 이미 재생 중. 버티기는 다른 동작으로 끊지 않는다
    if (C.isStride(clip) or C.isMid(clip)) and isOwner(z) then return end       -- 내가 시작한 동작의 방송이 늦게 왔다
    if z:isOnFloor() or z:isCrawling() or _fall[k] then return end
    local e = play(z, k, clip, dx, dy, "server")
    if C.isMid(clip) then e.d = C.MID_NEAR end   -- 칠 자리는 MidAim 이 알려 준다. 그 전의 자세는 거리와 상관없다
end

local function onMidAim(args)
    local zid = tonumber(args["zid"])
    local z = zid and findZombie(zid)
    if not z or z:isDead() or isOwner(z) then return end
    local e = _seq[zkey(z)]
    if e and e.clip == args["clip"] then mid.onAim(z, e, args) end
end

local function onMidHit(args)
    local p = mid.onHit(args)
    local z = p and findZombie(tonumber(args["zid"]))
    if not z or not isOwner(z) then return end
    local e = _seq[zkey(z)]
    if e and C.isMid(e.clip) then e.victim = p end
end

local STING = {}

function STING.StingWarn(z, k, e, a)
    if e or isOwner(z) or z:isOnFloor() or z:isCrawling() or _fall[k] then return end
    local dx, dy = facing(z)
    local skipMs = tonumber(a.skip)
    sting.begin(play(z, k, "StingWarn", dx, dy, skipMs and "server combo" or "server"), skipMs)
end

function STING.StingPierce(z, k, e, a)
    if isOwner(z) or z:isOnFloor() or z:isCrawling() or _fall[k] then return end
    local dx, dy, d = tonumber(a.dx), tonumber(a.dy), tonumber(a.d)
    if not e then   -- 워닝을 못 받았다 (늦게 불러온 좀비)
        if _seq[k] then return end
        e = play(z, k, "StingWarn", dx, dy, "server, no warning seen")
        sting.begin(e)
    end
    if e.phase == "warn" then sting.fire(z, e, dx, dy, d, a.low) end
end

function STING.StingAim(z, k, e, a)
    if not isOwner(z) then sting.onAim(z, e, a) end
end

function STING.StingDrag(z, k, e, a) sting.onDrag(z, e, a) end

function STING.StingFree(z, k, e, a) sting.onFree(z, e, a) end

function STING.StingDrop(z, k, e, a)
    if e and not isOwner(z) then finish(k, e, "owner: " .. tostring(a.why)) end
end

local function onSting(command, args)
    local zid = tonumber(args["zid"])
    local z = zid and findZombie(zid)
    if not z or z:isDead() then return end   -- 이 클라에는 없는 좀비
    local k = zkey(z)
    local e = _seq[k]
    STING[command](z, k, e and C.isSting(e.clip) and e or nil, args)
end

Events.OnServerCommand.Add(function(module, command, args)
    if module ~= C.NET or not args then return end
    local fn = command == "Play" and onPlay or command == "MidAim" and onMidAim or command == "MidHit" and onMidHit
        or STING[command] and function(a) onSting(command, a) end
    if not fn then return end
    local ok, err = pcall(fn, args)
    if not ok then print(LOG .. "ERROR command " .. command .. ": " .. tostring(err)) end
end)

return M
