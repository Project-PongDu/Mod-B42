-- 럼블러(자폭형 특수좀비) 클라 처리. 설계는 shared/KnoxRumbler.lua 머리 주석 참고.
--
--   * 모든 클라: 서버가 방송한 단계(Phase)를 받아 자기 쪽 좀비에 애니메이션 변수를 세우고 소리를 낸다.
--     roll 단계에서 자기 로컬 플레이어가 R.RAM_DIST 안이면 비틀거리게 하고 서버에 Ram 을 보고한다.
--   * 소유 클라: roll 은 바닐라 AI(walktoward·pathfind·lunge)가 방향을 잡고 구르기 클립이 이동을 낸다.
--     over 는 AI 를 멈추고(S.holdAI) 들이받은 방향으로 굴린 뒤 OverEnd 를 보고한다. down 은 바닐라 넉다운에 넘긴다.
--     swell 은 AI 를 멈춘다. 그 밖에 넘기·두드리기·먹기 등 바닐라 동작을 막는다(clientUpdate).
--   * 폭발(Burst): 럼블러를 안 그리고, 피·고름을 뿌리고, 고름 장판을 깐다. 장판은 클라마다 자기 화면에 깔고
--     자기 로컬 플레이어의 달리기만 막는다.

require "KnoxRumbler"
require "KnoxVariants/view"

local R   = KnoxRumbler
local S   = KnoxSlammer
local PH  = R.PH
local VIEW = KnoxVariantsView
local LOG = "[KnoxVariants][Rumbler] "

local SAFETY_MS    = 15000    -- 단계 통지가 끊겼을 때 스스로 풀리는 시간 (서버가 2초마다 다시 보낸다)
local THUMP_HOLD   = 1000     -- 두드리기 타이머: 0보다 크면 바닐라가 두드리기 대상을 스스로 버린다
local BITE_OUT_MS  = 250      -- 구르다 물기 상태에 들어가면 이만큼 뒤 물기를 끝낸 것으로 한다
local FALL_WAIT_MS = 700
local AHEAD_WAIT_MS = 2000   -- 먼저 넘긴 단계를 서버가 이 안에 확인해 주지 않으면 서버 상태로 돌아간다
local PUDDLE_TICK_MS = 150

-- 구르기가 실제로 나아가는 애니메이션 상태. 그 밖(멈춤·돌아보기 등)에서는 각도를 멈춘다
local MOVE_STATES  = { walktoward = true, pathfind = true, lunge = true, attack = true }
local FLOOR_STATES = { onground = true, ["getup-fromonback"] = true, ["getup-fromonfront"] = true, getup = true }

-- 우리 공 자세 노드(말기·구르기·움찔)가 깔려 있는 애니메이션 상태. 이 밖의 상태(머리에 총 맞은 반응 등)에서는
-- 단계 변수가 roll 이어도 화면에는 바닐라 동작이 나온다 (12-24 영상: 구르다 머리에 맞고 등으로 쓰러진 뒤 갑자기 공).
local BALL_STATES = { attack = true, attackvehicle = true, bumped = true, climbfence = true, climbwindow = true,
                      ["face-target"] = true, idle = true, lunge = true, pathfind = true, walktoward = true,
                      hitreaction = true, ["hitreaction-hit"] = true, staggerback = true }
local SHOT_DOWN_MS = 500   -- 머리에 맞은 반응(hitreaction-shothead-*)이 이만큼 지나면 쓰러진 자세로 본다 (영상 실측 약 0.7초에 누움)
local _stateAt = {}   -- [IsoZombie] = { name, t }  지금 애니메이션 상태에 들어온 시각

local _act     = {}   -- [키] = { z, zid, ph, seq, t0, ms, dx, dy, ... }
local _atkAt   = {}   -- [IsoZombie] = 물기 상태에 들어간 시각
local _puddles = {}   -- { untilMs, keys, objs, x, y, z }
local _slow    = {}   -- [IsoPlayer] = true  장판 위라 달리기를 막은 플레이어
local _swapIn  = {}   -- [좀비 또는 zid] = { ms, at, seq, done }  즉사한 럼블러 자리에 서버가 세운 대역
local _swapOut = {}   -- { x, y, z, untilMs, hid }  대역이 터질 때까지 숨길 원래 럼블러의 시체
local _launch  = {}   -- [키] = { zid, dx, dy, clip, at, t, last, sx, sy }  날아갈(날아가는) 로치
local _lastTick, _lastPuddle = nil, 0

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
    local list = cell and cell:getZombieList()
    if not list then return nil end
    for i = 0, list:size() - 1 do
        local z = list:get(i)
        if z and z:getOnlineID() == zid then return z end
    end
    return nil
end

local function stateOf(z) return S.normState(z:getCurrentActionContextStateName()) or "" end

-- ── 소리 ────────────────────────────────────────────────────────────────────
local function playOn(z, name)
    local ok, h = pcall(function() return z:getEmitter():playSound(name) end)
    if not ok or not h or h == 0 then
        print(LOG .. "sound failed name=" .. name .. " ok=" .. tostring(ok) .. " ret=" .. tostring(h))
        return nil
    end
    return h
end

local function stopOn(z, h)
    if z and h then pcall(function() z:getEmitter():stopSound(h) end) end
end

local function playAt(name, x, y, zf)
    local ok, h = pcall(function() return getWorld():getFreeEmitter(x, y, zf):playSound(name) end)
    if not ok then print(LOG .. "sound failed name=" .. name .. " err=" .. tostring(h)) end
end

-- ── 단계 ────────────────────────────────────────────────────────────────────
-- 재생 위치 변수는 지우지 않는다: clearVariable 은 값을 0 으로 만들어, 사라지는 중인 클립이 처음으로 되감기고
-- 구르기는 이동량까지 거꾸로 적용된다 (로치 발사에서 확인, clearLaunch 참고). 다음 단계가 시작할 때 새로 넣는다.
local function clearVars(z)
    z:setVariable(R.VAR_PHASE, "")
end

-- 부풀기에 들어갈 때의 자세에 맞는 말기를 고른다. 반환: 단계 이름, 시작 위치(0~1), 클립 길이(ms). 이미 공이면 nil
-- 단계 변수가 비어 있으면 바닐라 동작 중이다. 넘어진 럼블러는 늘 등을 대고 눕는다(fall 에서 setFallOnFront(false)).
local function pickTuck(e, z, tnow)
    local v, state = z:getVariableString(R.VAR_PHASE) or "", stateOf(z)
    if v == "fall" then
        if tnow - (e.prevT0 or tnow) >= R.TUCK_FALL_MS then return "tuckback", 0, R.TUCK_BACK_MS end
        return nil
    end
    if v == "curl" and (e.prevCurl or 1) < R.TUCK_CURL_MAX then return "tuck", 0, R.TUCK_MS end
    if v ~= "" and BALL_STATES[state] then return nil end   -- 화면에도 공이다
    if string.find(state, "shothead", 1, true) then
        local sa = _stateAt[z]
        local dur = sa and sa.name == state and (tnow - sa.t) or 0
        if dur < SHOT_DOWN_MS then return "tuck", 0, R.TUCK_MS end
        if z:isFallOnFront() then return nil end
        return "tuckback", 0, R.TUCK_BACK_MS
    end
    if z:isOnFloor() or state == "onground" then
        if z:isFallOnFront() then return nil end          -- 엎드린 자세용 클립은 없다
        return "tuckback", 0, R.TUCK_BACK_MS
    end
    if FLOOR_STATES[state] then return "tuck", R.TUCK_GETUP_AT, R.TUCK_MS end
    if z:isKnockedDown() then return nil end
    return "tuck", 0, R.TUCK_MS
end

local function resume(z)
    if S.resumeVanilla and not z:isDead() and not z:isOnFloor() and not z:isKnockedDown() then
        local raw, how = S.resumeVanilla(z)
        print(LOG .. "resume zid=" .. tostring(z:getOnlineID()) .. " anim=" .. tostring(raw) .. " how=" .. tostring(how))
    end
end

local function drop(k, e, why)
    stopOn(e.z, e.rollSnd)
    e.rollSnd = nil
    if e.z and not e.z:isDead() then
        if e.held and isOwner(e.z) then resume(e.z) end
        clearVars(e.z)
    end
    _act[k] = nil
    print(LOG .. "end zid=" .. tostring(e.zid) .. " ph=" .. tostring(e.ph) .. " why=" .. tostring(why))
end

-- 넘어뜨리기 (소유 클라). 플레이어 공격으로는 안 넘어지게 막으므로(clientUpdate) selfDown 으로 구분한다
local function fall(e)
    local z = e.z
    e.selfDown = true
    if e.held then
        e.held = false
        resume(z)
    end
    if stateOf(z) == "climbfence" then z:setVariable("ClimbFenceFinished", true) end
    z:setUsePhysicHitReaction(false)   -- 앞서 맞은 무기의 랙돌 표시가 남아 있으면 랙돌로 넘어진다
    z:setIgnoreMovement(false)
    z:setFallOnFront(false)
    z:knockDown(false)
    print(LOG .. "fall zid=" .. tostring(e.zid) .. " state=" .. tostring(z:getCurrentActionContextStateName()))
end

local function enter(e, tnow)
    local z, ph = e.z, e.ph
    if ph == PH.ROLL then
        -- 실제로 쫓아가기 시작할 때 몸을 만다(tickOne). 밀쳐져 비틀거리는 중이거나 표적을 잠깐 잡았다 놓친 경우엔
        -- 바닐라 모션 그대로 둔다 (12-23: 밀치면 제자리에서 공이 되던 문제)
        e.pending, e.curl, e.roll, e.ramSent = true, nil, nil, false
    elseif ph == PH.OVER then
        e.roll = e.roll or R.CURL_END_ROLL
        e.sx, e.sy = z:getX(), z:getY()
        z:setVariable(R.VAR_ROLL, e.roll)
        z:setVariable(R.VAR_PHASE, "roll")
        playOn(z, R.SND_RAM)
    elseif ph == PH.DOWN then
        z:setVariable(R.VAR_PHASE, "fall")
        if isOwner(z) then fall(e) end
    elseif ph == PH.SWELL then
        -- 서 있었거나 누워 있었으면 제자리에서 몸을 만 뒤 부푼다. 이미 공이면 바로 부푼다. 터지는 시각은 같다
        local tph, from, len = pickTuck(e, z, tnow)
        e.tuckPh, e.tuckFrom = tph, from or 0
        e.tuckMs = tph and math.min(len * (1 - from), e.ms * 0.4) or 0
        z:setVariable(R.VAR_SWELL, 0)
        if e.tuckMs > 0 then z:setVariable(R.VAR_TUCK, e.tuckFrom) end
        z:setVariable(R.VAR_PHASE, e.tuckMs > 0 and tph or "swell")
        print(LOG .. "swell start zid=" .. tostring(e.zid) .. " tuck=" .. tostring(tph) .. " tuckMs=" .. tostring(e.tuckMs) .. " var=" .. tostring(z:getVariableString(R.VAR_PHASE))
            .. " onFloor=" .. tostring(z:isOnFloor()) .. " front=" .. tostring(z:isFallOnFront()) .. " ms=" .. tostring(e.ms)
            .. " state=" .. stateOf(z))
        playOn(z, e.ms <= 1500 and R.SND_SWELL_SHORT or R.SND_SWELL)   -- 막힘·체력 0 모두 2.5초
    end
    if (ph == PH.ROLL and not e.pending) or ph == PH.OVER then
        if not e.rollSnd then e.rollSnd = playOn(z, R.SND_ROLL) end
    else
        stopOn(z, e.rollSnd)
        e.rollSnd = nil
    end
end

-- 소유 클라가 서버 답을 기다리지 않고 단계를 먼저 넘긴다 (들이받기 -> 더 구르기 -> 넘어짐).
-- 서버 왕복 동안 럼블러가 추격 상태로 남아 머뭇거리는 것을 없앤다. 서버 통보가 오면 번호만 맞춘다(onPhase)
local function goLocal(e, ph, tnow)
    print(LOG .. "local phase zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq) .. " " .. tostring(e.ph) .. " -> " .. tostring(ph)
        .. " state=" .. tostring(e.z:getCurrentActionContextStateName()))
    e.ph, e.t0, e.ahead, e.aheadAt = ph, tnow, true, tnow
    e.endSent, e.landed, e.retried = nil, nil, nil
    enter(e, tnow)
end

local function onPhase(args, zobj)
    local zid = tonumber(args["zid"])
    local z = zobj or findZombie(zid)
    if not z or z:isDead() then return end   -- 아직 안 보이는 좀비: 서버가 2초마다 다시 보낸다
    local k, ph, seq = keyOf(zid, z), args["ph"], tonumber(args["seq"])
    local e, tnow = _act[k], getTimestampMs()
    if ph == PH.NONE then
        if e then drop(k, e, "server none") end
        return
    end
    if e and e.z == z and e.seq == seq then
        e.heard = tnow
        return
    end
    if e and e.z == z and e.ahead and (ph == e.ph or (ph == PH.OVER and e.ph == PH.DOWN)) then
        -- 먼저 넘겨 둔 단계를 서버가 따라왔다: 다시 시작하지 않고 번호만 맞춘다
        e.seq, e.heard = seq, tnow
        print(LOG .. "local phase confirmed zid=" .. tostring(zid) .. " seq=" .. tostring(seq) .. " server=" .. tostring(ph)
            .. " local=" .. tostring(e.ph) .. " after=" .. tostring(tnow - e.aheadAt) .. "ms")
        if ph == e.ph then
            e.ahead = nil
        elseif e.pendEnd then
            -- 서버가 '더 구르기'를 확인하기 전에 이미 넘어졌다: 이제 맞는 번호로 끝을 알린다
            local pe = e.pendEnd
            e.pendEnd, e.aheadAt = nil, tnow
            R.sendClaim(getSpecificPlayer(0) or getPlayer(), "OverEnd", { ["zid"] = zid, ["seq"] = seq, ["d"] = pe.d, ["why"] = pe.why }, z)
        end
        return
    end
    local prev = e and e.z == z and e or nil
    e = { z = z, zid = zid, ph = ph, seq = seq, t0 = tnow, heard = tnow, ms = tonumber(args["ms"]) or 0,
          dx = tonumber(args["dx"]) or 0, dy = tonumber(args["dy"]) or 0,
          roll = prev and prev.roll, rollSnd = prev and prev.rollSnd, held = prev and prev.held,
          prevCurl = prev and prev.curl, prevT0 = prev and prev.t0 }
    _act[k] = e
    print(LOG .. "phase zid=" .. tostring(zid) .. " seq=" .. tostring(seq) .. " -> " .. tostring(ph)
        .. " owner=" .. tostring(isOwner(z)) .. " state=" .. tostring(z:getCurrentActionContextStateName()))
    enter(e, tnow)
end

-- ── 들이받기 (맞은 사람 클라) ─────────────────────────────────────────────────
-- 몸 충돌 이벤트가 아니라 거리로 본다: 바닐라는 0.72칸에서 물기 상태로 들어가 멈춰 서므로 몸이 안 닿을 수 있다
local function canRam(e, p)
    local z = e.z
    if p:isDead() or p:getVehicle() or p:isGhostMode() or p:isZombiesDontAttack() then return false end
    if math.abs(p:getZ() - z:getZ()) > 0.3 then return false end
    local dx, dy = p:getX() - z:getX(), p:getY() - z:getY()
    if dx * dx + dy * dy > R.RAM_DIST * R.RAM_DIST then return false end
    local a, b = z:getCurrentSquare(), p:getCurrentSquare()
    if not a or not b then return false end
    return a == b or not a:isBlockedTo(b)
end

-- 바닐라 IsoGameCharacter.attackFromWindowsLunge 와 같은 순서.
-- BumpFallType 은 안 넘어질 때도 꼭 넣는다: 비틀거림 노드(bumpStaggerFront/Behind)가 이 값으로 골라진다.
-- 비면 클립 없는 노드가 잡혀 bumped 상태가 안 끝나고, 이동이 막힌 채 굳는다 (12-23 인게임에서 발생)
local function stagger(p, z)
    local st = S.slamStateOf(p)
    if st ~= "standing" or p:isClimbing() then return "none(" .. st .. ")" end
    local side = z:isBehind(p) and "pushedBehind" or "pushedFront"
    local ctx = S.normState(p:getCurrentActionContextStateName()) or ""
    p:setIsAiming(false)
    p:clearVariable("BumpFallType")
    p:setBumpType("stagger")
    p:setBumpDone(false)
    p:setBumpFall(false)
    p:setBumpedChr(z)
    p:setBumpFallType(side)
    if string.sub(ctx, 1, 6) == "bumped" then
        p:setBumpStaggered(true)      -- 이미 부딪힌 상태: 변수만 바뀌어 노드가 바뀐다
    else
        p:reportEvent("wasBumped")
    end
    return "stagger(" .. side .. " from=" .. ctx .. ")"
end

R.staggerPlayer = stagger   -- KnoxVariants/scorpia.lua 의 반격도 쓴다

local function ramCheck(e)
    if e.ramSent then return end
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p and canRam(e, p) then
            e.ramSent = true
            e.ramAt = getTimestampMs()
            local f = e.z:getForwardDirection()
            local how = stagger(p, e.z)
            print(LOG .. "ram local player=" .. tostring(p:getUsername()) .. " zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq)
                .. " pose=" .. how .. " state=" .. tostring(e.z:getCurrentActionContextStateName()))
            local seq0, fx, fy = e.seq, f:getX(), f:getY()
            if isOwner(e.z) then
                e.dx, e.dy = fx, fy
                goLocal(e, PH.OVER, e.ramAt)
            end
            R.sendClaim(p, "Ram", { ["zid"] = e.zid, ["seq"] = seq0, ["dx"] = fx, ["dy"] = fy }, e.z)
            return
        end
    end
end

-- ── 들이받은 뒤 더 구르기 (소유 클라) ───────────────────────────────────────────
local function overTick(e, tnow, state)
    local z = e.z
    if e.endSent then return end
    if state == "bumped" then
        if e.held then e.held = false resume(z) end
        z:setBumpDone(true)
        S.finishBump(z)
    elseif S.HOLD_STATES.sprint[state] == "hold" or state == "pathfind" then
        if S.holdAI and S.holdAI(z) then e.held = true end
    end
    if e.dx ~= 0 or e.dy ~= 0 then z:setTargetAndCurrentDirection(e.dx, e.dy) end
    local mx, my = z:getX() - e.sx, z:getY() - e.sy
    local d = math.sqrt(mx * mx + my * my)
    local why = nil
    if tnow - e.t0 > 60 and (z:isCollidedThisFrame() or z:isCollidedWithVehicle() or state == "climbfence" or state == "climbwindow") then
        why = "blocked"
    elseif d >= R.OVER_DIST_MAX then
        why = "distance"
    elseif d >= R.OVER_DIST_MIN and e.roll >= R.OVER_FALL_FROM and e.roll <= R.OVER_FALL_TO then
        why = "angle"
    end
    if not why then return end
    e.endSent = true
    local reporter = getSpecificPlayer(0) or getPlayer()
    print(LOG .. "over end zid=" .. tostring(e.zid) .. " why=" .. why .. string.format(" d=%.2f roll=%.2f", d, e.roll))
    local confirmed, ds = not e.ahead, string.format("%.1f", d)
    goLocal(e, PH.DOWN, tnow)
    if confirmed then
        R.sendClaim(reporter, "OverEnd", { ["zid"] = e.zid, ["seq"] = e.seq, ["d"] = ds, ["why"] = why }, z)
    else
        e.pendEnd = { d = ds, why = why }
    end
end

-- 막힘 (소유 클라): 표적이 있는데 R.STUCK_MS 동안 R.STUCK_DIST 도 못 움직였고 앞에 부술 구조물·차가 있으면 서버에 알린다.
-- 맞아서 밀리는 중·바닥·표적 없음은 세지 않는다
local STUCK_SKIP = { bumped = true, staggerback = true, hitreaction = true, ["hitreaction-hit"] = true }
local function stuckTick(e, tnow, state)
    local z = e.z
    local t = z:getTarget()
    local dx, dy = z:getX() - (e.ax or z:getX()), z:getY() - (e.ay or z:getY())
    if not e.at or not t or STUCK_SKIP[state] or FLOOR_STATES[state] or dx * dx + dy * dy > R.STUCK_DIST * R.STUCK_DIST then
        e.ax, e.ay, e.at = z:getX(), z:getY(), tnow
        return
    end
    if e.stuckSent or tnow - e.at < R.STUCK_MS then return end
    local face, what = R.blockedFace(z, t)
    if not face then
        e.at = tnow
        print(LOG .. "stuck but nothing to break zid=" .. tostring(e.zid) .. " state=" .. state)
        return
    end
    e.stuckSent = true
    print(LOG .. "stuck zid=" .. tostring(e.zid) .. " face=" .. face .. " what=" .. what .. " state=" .. state
        .. string.format(" at %.1f,%.1f", z:getX(), z:getY()))
    R.sendClaim(getSpecificPlayer(0) or getPlayer(), "Stuck", { ["zid"] = e.zid, ["seq"] = e.seq, ["face"] = face, ["what"] = what }, z)
end

local function advance(e, dt, period)
    e.roll = (e.roll or R.CURL_END_ROLL) + dt / period
    while e.roll >= 1 do e.roll = e.roll - 1 end
    e.z:setVariable(R.VAR_ROLL, e.roll)
end

local function tickOne(k, e, tnow, dt, gdt)
    local z = e.z
    if not z or z:isDead() or not R.isRumbler(z) then
        stopOn(z, e.rollSnd)
        _act[k] = nil
        return
    end
    if tnow - e.heard > SAFETY_MS then
        drop(k, e, "safety timeout")
        return
    end
    if e.ahead and tnow - e.aheadAt > AHEAD_WAIT_MS then
        drop(k, e, "local phase unconfirmed")   -- 서버가 다음 통보(2초마다)로 자기 상태를 다시 준다
        return
    end
    local owner, state = isOwner(z), stateOf(z)
    if e.ph == PH.ROLL then
        -- 구르다 어깨빵: 구르기 노드가 바닐라 어깨빵 클립을 가려 상태가 안 끝나므로 바로 끝낸다
        if state == "bumped" and not e.pending then
            if S.finishBump(z) and not e.bumped then
                print(LOG .. "bump suppressed while rolling zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq))
            end
            e.bumped = true
        else
            e.bumped = nil
        end
        if e.pending then
            if not MOVE_STATES[state] then return end
            e.pending, e.curl = nil, 0
            z:setVariable(R.VAR_CURL, 0)
            z:setVariable(R.VAR_PHASE, "curl")
            if not e.rollSnd then e.rollSnd = playOn(z, R.SND_ROLL) end
            print(LOG .. "curl start zid=" .. tostring(e.zid) .. " state=" .. state .. " waited=" .. tostring(tnow - e.t0) .. "ms")
        end
        if e.curl then
            e.curl = e.curl + gdt / R.CURL_MS
            if e.curl >= 0.999 then
                e.curl, e.roll = nil, R.CURL_END_ROLL
                z:setVariable(R.VAR_CURL, 0.999)
                z:setVariable(R.VAR_ROLL, e.roll)
                z:setVariable(R.VAR_PHASE, "roll")
            else
                z:setVariable(R.VAR_CURL, e.curl)
            end
        else
            if MOVE_STATES[state] then advance(e, gdt, state == "lunge" and R.ROLL_LUNGE_MS or R.ROLL_MS) end
            -- 소유 클라가 아니면 서버 답을 기다린다. 답이 없으면 다시 판정한다 (안 그러면 플레이어 옆에 붙어 선 채로 굳는다)
            if e.ramSent and tnow - (e.ramAt or 0) > R.RAM_RETRY_MS then
                e.ramSent = false
                print(LOG .. "ram unanswered, retry zid=" .. tostring(e.zid) .. " seq=" .. tostring(e.seq))
            end
            ramCheck(e)
            if owner and _act[k] == e and e.ph == PH.ROLL then stuckTick(e, tnow, state) end
        end
        -- 재로드·재초기화로 변수가 지워졌으면 다시 세운다
        if _act[k] == e and e.ph == PH.ROLL and z:getVariableString(R.VAR_PHASE) ~= (e.curl and "curl" or "roll") then
            z:setVariable(R.VAR_PHASE, e.curl and "curl" or "roll")
        end
    elseif e.ph == PH.OVER then
        if not e.endSent then advance(e, gdt, R.ROLL_MS) end
        if owner then overTick(e, tnow, state) end
    elseif e.ph == PH.DOWN then
        if FLOOR_STATES[state] then
            if z:getVariableString(R.VAR_PHASE) ~= "" then z:setVariable(R.VAR_PHASE, "") end
            e.landed = true
        elseif e.landed and not z:isOnFloor() then
            -- 서버는 일어나는 중을 못 본다(getup-fromOnBack·staggerback-knockeddown 이 realState 목록에 없어 idle 로 온다)
            if owner and not e.endSent and not e.ahead then
                e.endSent = true
                print(LOG .. "got up zid=" .. tostring(e.zid) .. " state=" .. state .. " after=" .. tostring(tnow - e.t0) .. "ms")
                R.sendClaim(getSpecificPlayer(0) or getPlayer(), "GotUp", { ["zid"] = e.zid, ["seq"] = e.seq }, z)
            end
        elseif owner and not e.landed and not e.retried and tnow - e.t0 > FALL_WAIT_MS
            and state ~= "falldown" and state ~= "staggerback-knockeddown" then
            e.retried = true
            print(LOG .. "fall retry zid=" .. tostring(e.zid) .. " state=" .. state)
            fall(e)
        end
    elseif e.ph == PH.SWELL then
        local el, tuck = tnow - e.t0, e.tuckMs or 0
        local pr = math.max(0, math.min((el - tuck) / math.max(e.ms - tuck, 1), 0.999))
        local want = el < tuck and e.tuckPh or "swell"
        if tuck > 0 then z:setVariable(R.VAR_TUCK, math.min(e.tuckFrom + (1 - e.tuckFrom) * el / tuck, 0.999)) end
        z:setVariable(R.VAR_SWELL, pr)
        if z:getVariableString(R.VAR_PHASE) ~= want then z:setVariable(R.VAR_PHASE, want) end
        if owner then
            if S.HOLD_STATES.sprint[state] == "hold" or state == "pathfind" then
                if S.holdAI and S.holdAI(z) then e.held = true end
            end
            -- 폭발 중심: 서버의 좀비 좌표는 늦으므로 실제 자리를 알려 준다 (멈춘 뒤 한 번, 끝나기 직전 한 번)
            if (not e.atSent and tnow - e.t0 > 150) or (e.atSent == 1 and pr > 0.8) then
                e.atSent = (e.atSent or 0) + 1
                R.sendClaim(getSpecificPlayer(0) or getPlayer(), "At", { ["zid"] = e.zid, ["seq"] = e.seq,
                    ["x"] = string.format("%.2f", z:getX()), ["y"] = string.format("%.2f", z:getY()) }, z)
            end
            -- 부푸는 동안 맞아도 여유분이 바닥나 먼저 죽지 않게 한다 (체력 스냅샷 감시와 안 싸우는 통로)
            if z:getHealth() < R.HP_BUFFER - 1 and R.restoreHealth then R.restoreHealth(z, R.HP_BUFFER) end
        end
    end
end

-- ── 바닐라 동작 차단 (client/KnoxVariants/variants.lua 가 모든 클라에서 매 프레임 부른다) ─────────
-- 즉사 대역 (12-24): 한 방에 죽은 럼블러는 시체라 부풀릴 수 없다. 서버가 그 자리에 새 럼블러를 세우고
-- DeadSwap 으로 알린다. 클라는 죽어 가는 원래 럼블러와 그 시체를 숨기고, 대역이 보이는 즉시 부풀기를 시작한다
-- (Phase 는 좀비가 보이기 전에 오면 버려지고 2초 뒤에야 다시 오므로 기다리지 않는다).
local function swapInUpdate(z)
    local zid = z:getOnlineID()
    local sw = _swapIn[z] or (zid >= 0 and _swapIn[zid]) or nil
    if not sw then return end
    local tnow = getTimestampMs()
    if tnow - sw.at > sw.ms + 1500 then
        _swapIn[z] = nil
        if zid >= 0 then _swapIn[zid] = nil end
        return
    end
    z:setAlphaAndTarget(1.0)   -- 새 좀비는 서서히 나타나는데, 그러면 원래 몸이 사라진 자리가 잠깐 빈다
    if sw.done then return end
    sw.done = true
    local left = math.max(sw.ms - (tnow - sw.at), 300)
    print(LOG .. "stand-in seen zid=" .. tostring(zid) .. " after=" .. tostring(tnow - sw.at) .. "ms left=" .. tostring(left))
    R.clientHandler("Phase", { ["zid"] = zid, ["ph"] = PH.SWELL, ["seq"] = sw.seq, ["ms"] = left }, z)
end

local function onDeadSwap(args, zobj)
    local zid, nz = tonumber(args["zid"]), tonumber(args["nz"])
    local x, y, zf, ms = tonumber(args["x"]), tonumber(args["y"]), tonumber(args["z"]), tonumber(args["ms"]) or 0
    local tnow = getTimestampMs()
    local old = zobj or findZombie(zid)
    if old then
        local k = keyOf(zid, old)
        local e = _act[k]
        if e then
            stopOn(old, e.rollSnd)
            _act[k] = nil
        end
        clearVars(old)
        old:setDoRender(false)
        old:getModData()[R.BOOM_KEY] = "swap"   -- 시체가 이 표식을 물려받는다 (swapOutTick 이 찾는다)
    end
    _swapOut[#_swapOut + 1] = { x = x, y = y, z = zf, untilMs = tnow + ms + 2000, hid = 0 }
    local sw = { ms = ms, at = tnow, seq = tonumber(args["seq"]) or 0 }
    if args["nzObj"] then _swapIn[args["nzObj"]] = sw elseif nz and nz >= 0 then _swapIn[nz] = sw end
    print(LOG .. "dead swap zid=" .. tostring(zid) .. " -> stand-in zid=" .. tostring(nz) .. " oldHidden=" .. tostring(old ~= nil)
        .. " ms=" .. tostring(ms))
end

local function swapOutTick(tnow)
    local cell = getCell()
    for i = #_swapOut, 1, -1 do
        local o = _swapOut[i]
        if tnow > o.untilMs then
            print(LOG .. "dead swap done at " .. tostring(math.floor(o.x)) .. "," .. tostring(math.floor(o.y)) .. " corpsesHidden=" .. tostring(o.hid))
            table.remove(_swapOut, i)
        elseif cell then
            for dy = -2, 2 do
                for dx = -2, 2 do
                    local sq = cell:getGridSquare(math.floor(o.x) + dx, math.floor(o.y) + dy, o.z)
                    local list = sq and sq:getDeadBodys()
                    if list then
                        for n = 0, list:size() - 1 do
                            local b = list:get(n)
                            if b:getDoRender() and b:getModData()[R.BOOM_KEY] == "swap" then
                                b:setDoRender(false)
                                o.hid = o.hid + 1
                            end
                        end
                    end
                end
            end
        end
    end
end

function R.clientUpdate(z)
    if z:isDead() then _atkAt[z], _stateAt[z] = nil, nil return end
    swapInUpdate(z)
    local sname, sa = stateOf(z), _stateAt[z]
    if not sa or sa.name ~= sname then _stateAt[z] = { name = sname, t = getTimestampMs() } end
    if not z:isNoTeeth() then z:setNoTeeth(true) end
    z:setThumpTimer(THUMP_HOLD)                      -- 두드리기·문 열기·창문 깨기
    if not isOwner(z) then return end
    local e = _act[keyOf(z:getOnlineID(), z)]
    local state = stateOf(z)
    z:setBecomeCrawler(false)
    z:setCanCrawlUnderVehicle(false)
    if z:getEatBodyTarget() then z:setEatBodyTarget(nil, false) end
    if state == "climbfence" then z:setVariable("ClimbFenceFinished", true)
    elseif state == "climbwindow" then z:setVariable("ClimbWindowFinished", true) end
    -- 플레이어 공격으로는 안 넘어진다 (들이받은 뒤 스스로 넘어지는 것만 허용)
    if z:isKnockedDown() and not z:isOnFloor() and not (e and e.selfDown) then
        z:setKnockedDown(false)
        print(LOG .. "knockdown cancelled zid=" .. tostring(z:getOnlineID()) .. " state=" .. state)
    end
    -- 우리 노드가 물기 클립을 덮어 물기가 끝나는 신호가 안 나온다. 직접 끝낸다
    if state == "attack" then
        local t = getTimestampMs()
        _atkAt[z] = _atkAt[z] or t
        if t - _atkAt[z] >= BITE_OUT_MS and not (e and e.held) then
            z:setVariable("ZombieBiteDone", true)
            _atkAt[z] = t
        end
    else
        _atkAt[z] = nil
    end
end

-- ── 로치 발사 ─────────────────────────────────────────────────────────────────
-- 서버가 방향과 클립을 정해 방송한다. 모든 클라가 자기 화면에서 클립을 재생하고, 이동은 소유 클라의 클립 이동량이 한다.
local LAUNCH_HOLD = { walktoward = true, lunge = true, idle = true, ["face-target"] = true, attack = true,
                      thump = true, pathfind = true, turn = true }

local function onLaunch(args, zobj)
    local zid = tonumber(args["zid"])
    local dx, dy, clip = tonumber(args["dx"]), tonumber(args["dy"]), args["clip"]
    if not zid or not dx or not dy or type(clip) ~= "string" then
        print(LOG .. "launch ignored: bad args zid=" .. tostring(args["zid"]) .. " clip=" .. tostring(clip))
        return
    end
    _launch[keyOf(zid, zobj)] = { zid = zid, dx = dx, dy = dy, clip = clip, at = getTimestampMs() }
end

-- 재생 위치 변수는 지우지 않고 끝(0.999)에 둔다 (12-23 인게임).
-- clearVariable 은 슬롯을 남긴 채 값만 0 으로 만든다 (AnimationVariableSource.clearVariable -> slot.clear).
-- 그러면 사라지는 중(m_BlendOutTime)인 발사 트랙이 0초(도약 자세)로 되감기고, 루트모션도 끝->처음으로
-- 거꾸로 계산돼 좌표가 뒤로 끌려간다: 착지 직후 몸이 떠올랐다가 떨어진 자리보다 뒤에서 나타났다.
local function clearLaunch(z)
    z:setVariable(R.VAR_LAUNCH, "")
    z:setVariable(R.VAR_LAUNCH_T, 0.999)
end

-- variants.lua updateRoach 가 모든 클라에서 매 프레임 부른다 (기어가기로 바꾼 뒤). 반환 true = 날아가는 중
function R.roachUpdate(z)
    local k = keyOf(z:getOnlineID(), z)
    local e = _launch[k]
    if not e then return false end
    if z:isDead() then
        _launch[k] = nil
        return false
    end
    local tnow, owner = getTimestampMs(), isOwner(z)
    if not e.t then
        if tnow - e.at > R.LAUNCH_WAIT_MS then
            _launch[k] = nil
            print(LOG .. "launch dropped (roach seen too late) zid=" .. tostring(e.zid) .. " after=" .. tostring(tnow - e.at) .. "ms")
            return false
        end
        e.t, e.last, e.sx, e.sy = 0, tnow, z:getX(), z:getY()
        z:setAlphaAndTarget(1.0)   -- 새로 나타난 좀비는 서서히 보이는데, 그러면 비행 앞부분이 안 보인다
        z:setTargetAndCurrentDirection(e.dx, e.dy)
        print(LOG .. "launch start zid=" .. tostring(e.zid) .. " clip=" .. e.clip .. string.format(" dir=%.2f,%.2f", e.dx, e.dy)
            .. " owner=" .. tostring(owner) .. " state=" .. stateOf(z) .. " waited=" .. tostring(tnow - e.at) .. "ms")
    end
    e.t = e.t + math.min(tnow - e.last, 250) * getGameTime():getTrueMultiplier()
    e.last = tnow
    if owner then
        if LAUNCH_HOLD[stateOf(z)] and S.holdAI and S.holdAI(z) then e.held = true end
        z:setTargetAndCurrentDirection(e.dx, e.dy)
    end
    if e.t < R.LAUNCH_MS then
        z:setVariable(R.VAR_LAUNCH_T, math.min(e.t / R.LAUNCH_MS, 0.999))
        if z:getVariableString(R.VAR_LAUNCH) ~= e.clip then z:setVariable(R.VAR_LAUNCH, e.clip) end
        return true
    end
    _launch[k] = nil
    clearLaunch(z)
    local mx, my = z:getX() - e.sx, z:getY() - e.sy
    local raw, how = nil, "remote"
    if owner then
        how = "not held"
        if e.held and S.resumeVanilla then raw, how = S.resumeVanilla(z) end
    end
    print(LOG .. "launch end zid=" .. tostring(e.zid) .. " clip=" .. e.clip .. string.format(" d=%.2f", math.sqrt(mx * mx + my * my))
        .. " owner=" .. tostring(owner) .. " held=" .. tostring(e.held == true) .. " anim=" .. tostring(raw) .. " how=" .. tostring(how))
    return false
end

-- ── 고름 장판 ─────────────────────────────────────────────────────────────────
-- 장판 그림: 웅덩이 하나를 통째로 그려 21칸으로 자른 것 (textures/KnoxVariants/RumblerPus_<모양>_<dx+2>_<dy+2>.png).
-- 칸마다 바닥이 아닌 오브젝트로 올리고, 스프라이트에 FloorOverlay 속성을 준다 (12-23):
--   · 그리는 순서(FBORenderCell): 바닥(+바닥 덧그림) -> 눈 -> 피 -> 풀·시체 -> 일반 오브젝트. 바닥 덧그림은 눈에 덮이고,
--     일반 오브젝트는 눈 위에 그려진다.
--   · 깊이(IsoSprite.setupTileDepth): FloorOverlay 스프라이트는 바닥 평면 깊이로 그려져 캐릭터·좀비·시체·아이템을 안 가린다.
--     속성이 없으면 세워진 판 깊이라 캐릭터 위를 덮는다 (처음 구현이 그랬다).
-- 이 클라 화면에만 올리고 전송하지 않는다. 서버가 칸의 오브젝트를 번호로 가리키므로 항상 목록 맨 뒤에 둔다 (pusKeepLast).
local PUS_SHAPES = 2
local _pusSpr = {}
local _pusFlat = nil   -- FloorOverlay 속성이 실제로 들어갔는지 (nil = 미확인)
local function pusSprite(shape, dx, dy)
    local name = "RumblerPus_" .. shape .. "_" .. (dx + 2) .. "_" .. (dy + 2)
    local spr = _pusSpr[name]
    if not spr then
        spr = IsoSprite.new()
        spr:LoadSingleTexture("media/textures/KnoxVariants/" .. name .. ".png")
        spr:setName("Knox" .. name)   -- 이름 없는 스프라이트는 우클릭 메뉴 등 바닐라 Lua 가 이름을 읽다 죽을 수 있다
        local props = spr:getProperties()
        local ok, err = pcall(function() props:set(IsoFlagType.FloorOverlay) end)
        if not ok or not props:has(IsoFlagType.FloorOverlay) then
            pcall(function() props:set("FloorOverlay", "") end)
        end
        local flat = props:has(IsoFlagType.FloorOverlay)
        if _pusFlat == nil or (_pusFlat and not flat) then
            _pusFlat = flat
            print(LOG .. "pus sprite FloorOverlay=" .. tostring(flat) .. " firstTry=" .. tostring(ok)
                .. (ok and "" or (" err=" .. tostring(err))))
        end
        _pusSpr[name] = spr
    end
    return spr
end

local function sqKey(x, y, z) return x .. "," .. y .. "," .. z end

local function puddle(x, y, zf)
    local cell = getCell()
    local ix, iy, r = math.floor(x), math.floor(y), R.PUDDLE_R
    local pd = { untilMs = getTimestampMs() + R.PUDDLE_MS, keys = {}, objs = {}, x = ix, y = iy, z = zf }
    local shape = ZombRand(PUS_SHAPES) + 1
    local n, over = 0, 0
    for dy = -r, r do
        for dx = -r, r do
            local sq = dx * dx + dy * dy <= r * r + 1.5 and cell:getGridSquare(ix + dx, iy + dy, zf) or nil
            local floor = sq and sq:TreatAsSolidFloor() and sq:getFloor() or nil
            if floor and not LosUtil.lineClearCollide(ix, iy, zf, ix + dx, iy + dy, zf, false) then
                local spr = pusSprite(shape, dx, dy)
                if _pusFlat then
                    local obj = IsoObject.new(cell, sq, spr)
                    sq:AddTileObject(obj)
                    pd.objs[#pd.objs + 1] = { sq = sq, obj = obj }
                    over = over + 1
                else
                    -- 속성이 안 들어가면 오브젝트가 캐릭터를 덮으므로 예전 방식(바닥 덧그림, 눈에는 덮인다)으로 깐다
                    floor:addAttachedAnimSprite(spr)
                    pd.objs[#pd.objs + 1] = { floor = floor, spr = spr }
                end
                pd.keys[sqKey(ix + dx, iy + dy, zf)] = true
                n = n + 1
            end
        end
    end
    _puddles[#_puddles + 1] = pd
    print(LOG .. "puddle at " .. ix .. "," .. iy .. "," .. zf .. " squares=" .. n .. " shape=" .. shape
        .. " overlayObjs=" .. over)
end

local function puddleRemove(pd, why)
    local removed, missing = 0, 0
    for _, v in ipairs(pd.objs) do
        if v.obj then
            local ok, err = pcall(function()
                local objs = v.sq:getObjects()
                if objs and objs:contains(v.obj) then
                    v.sq:RemoveTileObject(v.obj, false)
                    removed = removed + 1
                else
                    missing = missing + 1
                end
            end)
            if not ok then print(LOG .. "puddle object remove failed err=" .. tostring(err)) end
        else
            local list = v.floor:getAttachedAnimSprite()
            if list then
                for i = list:size() - 1, 0, -1 do
                    if list:get(i):getParentSprite() == v.spr then
                        v.floor:RemoveAttachedAnim(i)
                        break
                    end
                end
            end
        end
    end
    print(LOG .. "puddle gone at " .. pd.x .. "," .. pd.y .. "," .. pd.z .. " why=" .. why
        .. " removed=" .. removed .. " missing=" .. missing)
end

-- 장판 오브젝트를 칸의 오브젝트 목록 맨 뒤로 유지한다.
-- 서버는 칸의 오브젝트를 목록 번호로 가리킨다(RemoveItemFromSquarePacket.index). 이 클라에만 있는 오브젝트가
-- 중간에 끼면 그 뒤 번호가 하나씩 밀려 엉뚱한 것이 지워진다. 장판이 깔린 뒤 그 칸에 무언가 추가되면 뒤로 다시 옮긴다.
local function pusKeepLast(pd)
    for _, v in ipairs(pd.objs) do
        if v.obj then
            local objs = v.sq:getObjects()
            local n = objs and objs:size() or 0
            if n > 1 and objs:get(n - 1) ~= v.obj and objs:contains(v.obj) then
                objs:remove(v.obj)
                objs:add(v.obj)
                print(LOG .. "puddle object moved to end at " .. v.sq:getX() .. "," .. v.sq:getY() .. " objects=" .. n)
            end
        end
    end
end

local function setSlow(p, on, why)
    if on == (_slow[p] == true) then return end
    _slow[p] = on or nil
    p:setAllowRun(not on)
    p:setAllowSprint(not on)
    print(LOG .. "run " .. (on and "blocked" or "restored") .. " player=" .. tostring(p:getUsername()) .. " why=" .. why)
end

local function puddleTick(tnow)
    for i = #_puddles, 1, -1 do
        local pd = _puddles[i]
        local okLast, errLast = pcall(pusKeepLast, pd)
        if not okLast then print(LOG .. "puddle keep-last failed err=" .. tostring(errLast)) end
        if tnow >= pd.untilMs then
            puddleRemove(pd, "expired")
            table.remove(_puddles, i)
        end
    end
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p then
            local inside = false
            if #_puddles > 0 and not p:isDead() and not p:getVehicle() and not p:isZombiesDontAttack() then
                local key = sqKey(math.floor(p:getX()), math.floor(p:getY()), math.floor(p:getZ()))
                for _, pd in ipairs(_puddles) do
                    if pd.keys[key] then inside = true break end
                end
            end
            setSlow(p, inside, inside and "in puddle" or "left puddle")
        end
    end
end

-- ── 폭발 파편 (연출만) ─────────────────────────────────────────────────────────
-- 터질 때 팔다리·살덩이·창자·뼛조각이 사방으로 튀고 피안개가 퍼진다 (12-24 사용자 지시: 판정 없이 연출만,
-- 고깃덩어리가 터지는 느낌). 종류·개수·거리는 KnoxRumbler.lua R.GIB_SETS.
-- 클라마다 따로 만든다(전송 없음, 위치는 클라마다 다르다). 월드 오브젝트가 아니라 화면 좌표로 직접 그린다:
-- 프레임마다 움직여도 청크 다시 그리기가 없고 조각은 맵·세이브에 안 남는다.
-- 대신 깊이가 없어 캐릭터·벽 위에 그려진다 (안 보이는 칸에 있으면 안 그린다).
-- 그리는 시점은 월드를 그린 직후(OnPostRender, IngameState 가 IsoWorld.render 바로 뒤에 부른다).
-- 처음엔 OnPreUIDraw 였는데 UI 는 월드보다 낮은 주기로 따로 그려져서(UIManager.useUiFbo), 카메라가 움직이면
-- 조각만 몇 프레임씩 제자리에 멈췄다 따라가 떨려 보였다 (12-24 04:52 영상: 월드 120Hz, 조각 40Hz).
-- 월드 패스의 좌표는 확대 전 화면 픽셀이라 isoToScreenX/Y(UI 좌표, 확대로 나눈 값)에 확대 배율을 곱해 쓴다.
-- 떨어진 조각은 남지 않고 바로 녹는다: 납작하게 퍼지며 고름색으로 변해 사라진다.
local GIB_CHECK_MS = 250     -- 떨어진 조각의 밝기·시야를 다시 재는 간격
local _gibs = {}
local _mist = {}
local _gibTex = {}
-- 그림은 처음 요청할 때 백그라운드에서 읽힌다. 다 읽히기 전에 그리면 엔진이 빨강·흰색 체크무늬(오류 그림)를 대신 그린다
-- (12-24 인게임: 첫 폭발만 체크무늬). 그래서 게임 시작 때 미리 요청해 두고(preloadGibTex), 준비 안 된 그림은 그리지 않는다.
local function gibTex(name)
    local t = _gibTex[name]
    if t == nil then
        t = getTexture("media/textures/KnoxVariants/RumblerGib_" .. name .. ".png") or false
        _gibTex[name] = t
        if not t then print(LOG .. "gib texture missing name=" .. tostring(name)) end
    end
    if not t then return nil end
    local ready = t.isReady
    if ready and not ready(t) then return nil end
    return t
end

local function preloadGibTex()
    local n, ready = 0, 0
    local names = { "Mist" }
    for _, set in ipairs(R.GIB_SETS) do
        for _, id in ipairs(set.tex) do names[#names + 1] = id end
    end
    for _, name in ipairs(names) do
        if _gibTex[name] == nil then n = n + 1 end
        if gibTex(name) then ready = ready + 1 end
    end
    print(LOG .. "gib textures preload requested=" .. tostring(n) .. " readyNow=" .. tostring(ready))
end
Events.OnGameStart.Add(preloadGibTex)

local function spawnGibs(x, y, zf)
    local tnow, cell = getTimestampMs(), getCell()
    local ix, iy = math.floor(x), math.floor(y)
    local made = 0
    for _, set in ipairs(R.GIB_SETS) do
        local base, kinds = ZombRand(360), #set.tex
        local first = ZombRand(kinds)
        for i = 1, set.n do
            local a = math.rad(base + (i - 1) * 360 / set.n + ZombRand(31) - 15)
            local ux, uy = math.cos(a), math.sin(a)
            local d = set.min + ZombRand(1001) / 1000 * (set.max - set.min)
            -- 벽·닫힌 문에 막히면 그 앞에 떨어진다
            while d > 0.6 and LosUtil.lineClearCollide(ix, iy, zf, math.floor(x + ux * d), math.floor(y + uy * d), zf, false) do
                d = d - 0.5
            end
            local sq = cell and cell:getGridSquare(math.floor(x + ux * d), math.floor(y + uy * d), zf)
            if sq and sq:TreatAsSolidFloor() then
                made = made + 1
                _gibs[#_gibs + 1] = {
                    x0 = x, y0 = y, z = zf, dx = ux * d, dy = uy * d, t0 = tnow,
                    fly = set.fly * (0.7 + 0.5 * d / set.max),
                    h = set.h * (0.6 + ZombRand(801) / 1000),
                    tex = set.tex[(first + i) % kinds + 1], rot0 = math.rad(ZombRand(360)),
                    spin = (ZombRand(2) == 0 and 1 or -1) * math.rad(360 + ZombRand(540)),
                    size = set.size * (0.8 + ZombRand(401) / 1000), flip = ZombRand(2) == 0,
                    melt = set.melt * (0.8 + ZombRand(501) / 1000), splat = set.splat, chk = 0,
                }
            end
        end
    end
    while #_gibs > R.GIB_MAX do table.remove(_gibs, 1) end
    for i = 1, R.GIB_MIST_N do
        local a = math.rad(ZombRand(360))
        local d = i == 1 and 0 or 0.5 + ZombRand(701) / 1000
        _mist[#_mist + 1] = { x0 = x, y0 = y, z = zf, dx = math.cos(a) * d, dy = math.sin(a) * d, t0 = tnow,
            size = (i == 1 and 1.3 or 0.8) + ZombRand(301) / 1000, rot = math.rad(ZombRand(360)) }
    end
    print(LOG .. "gibs spawned n=" .. tostring(made) .. " total=" .. tostring(#_gibs) .. " mist=" .. tostring(#_mist)
        .. " at " .. tostring(ix) .. "," .. tostring(iy) .. "," .. tostring(zf))
end

-- 가운데 (sx, sy), 가로 반폭 hw·세로 반폭 hh, 각도 a 의 네모를 그린다. squash = 회전 뒤 세로 누름, r·g·b·alpha = 0~1
local function drawQuad(rdr, tex, sx, sy, hw, hh, a, squash, flip, r, g, b, alpha)
    local c, s = math.cos(a), math.sin(a)
    local cx, sxx = c * hw * (flip and -1 or 1), s * hw * (flip and -1 or 1)
    local cy, syy = c * hh, s * hh
    local x1, y1 = sx + (-cx + syy), sy + (-sxx - cy) * squash
    local x2, y2 = sx + (cx + syy), sy + (sxx - cy) * squash
    local x3, y3 = sx + (cx - syy), sy + (sxx + cy) * squash
    local x4, y4 = sx + (-cx - syy), sy + (-sxx + cy) * squash
    local col = math.floor(alpha * 255) * 16777216 + math.floor(b * 255) * 65536 + math.floor(g * 255) * 256 + math.floor(r * 255)   -- ABGR
    if col >= 2147483648 then col = col - 4294967296 end
    rdr:render(tex, x1, y1, x2, y2, x3, y3, x4, y4, col, col, col, col)
end

local function lightOf(sq)
    return math.max(0.25, math.min(sq:getLightLevel(0), 1))
end

-- scale = isoToScreenX/Y 값에 곱할 배율 (월드 패스 = 확대 배율, UI 패스 = 1)
-- draw = false 면 그리지 않고 진행만 시킨다 (Viewpoint 1·3인칭: 아이소 화면 좌표가 3D 화면과 안 맞는다). 떨어진 자리의 피는 그대로 묻는다
local function drawGibs(scale, draw)
    if #_gibs == 0 and #_mist == 0 then return end
    local tnow, cell, rdr = getTimestampMs(), getCell(), getRenderer()
    if not cell then
        _gibs, _mist = {}, {}
        return
    end
    local ref = _gibs[1] or _mist[1]
    -- 화면에서 한 칸 마름모의 폭 (확대 배율이 같으니 프레임마다 한 번만 잰다)
    local tileW = draw and 2 * scale * math.abs(isoToScreenX(0, ref.x0 + 1, ref.y0, ref.z) - isoToScreenX(0, ref.x0, ref.y0, ref.z)) or 0
    for i = #_gibs, 1, -1 do
        local g = _gibs[i]
        local el = tnow - g.t0
        if el > g.fly + g.melt then
            table.remove(_gibs, i)
        else
            local t = math.min(el / g.fly, 1)
            local px, py = g.x0 + g.dx * t, g.y0 + g.dy * t
            if t < 1 or tnow - g.chk >= GIB_CHECK_MS then
                g.chk = tnow
                local sq = cell:getGridSquare(math.floor(px), math.floor(py), g.z)
                g.see = sq ~= nil and sq:isCanSee(0)
                if g.see then g.lv = lightOf(sq) end
                if t >= 1 and not g.landed then
                    g.landed = true
                    if sq and g.splat > 0 then addBloodSplat(sq, g.splat) end
                end
            end
            local tex = draw and g.see and gibTex(g.tex)
            if tex then
                local pz = g.z + g.h * 4 * t * (1 - t)
                local half = 0.21 * tileW * g.size
                local squash = t < 0.85 and 1 or (1 - 0.4 * math.min((t - 0.85) / 0.15, 1))   -- 바닥에 누우면 납작하게
                -- 녹기: 떨어진 뒤 m 0→1. 옆으로 퍼지고 더 납작해지며 고름색으로 바뀌고, 뒤 60% 동안 흐려진다
                local m = t < 1 and 0 or math.min((el - g.fly) / g.melt, 1)
                local lv = g.lv
                drawQuad(rdr, tex, isoToScreenX(0, px, py, pz) * scale, isoToScreenY(0, px, py, pz) * scale,
                    half * (1 + 0.35 * m), half * (1 - 0.3 * m), g.rot0 + g.spin * t, squash * (1 - 0.45 * m), g.flip,
                    lv * (1 - 0.25 * m), lv * (1 - 0.1 * m), lv * (1 - 0.7 * m), m < 0.4 and 1 or 1 - (m - 0.4) / 0.6)
            end
        end
    end
    for i = #_mist, 1, -1 do
        local m = _mist[i]
        local t = (tnow - m.t0) / R.GIB_MIST_MS
        if t >= 1 then
            table.remove(_mist, i)
        else
            local e = 1 - (1 - t) * (1 - t)                 -- 처음에 확 퍼지고 느려진다
            local px, py, pz = m.x0 + m.dx * e, m.y0 + m.dy * e, m.z + 0.2 + 0.12 * e
            local sq = cell:getGridSquare(math.floor(px), math.floor(py), m.z)
            local tex = draw and sq and sq:isCanSee(0) and gibTex("Mist")
            if tex then
                local half, lv = tileW * m.size * (0.25 + 0.6 * e), lightOf(sq)
                drawQuad(rdr, tex, isoToScreenX(0, px, py, pz) * scale, isoToScreenY(0, px, py, pz) * scale, half, half,
                    m.rot, 0.8, false, lv, lv, lv, 1 - t)
            end
        end
    end
end

local _gibPassLogged = false
local _gibPerspLogged = false
local function gibPass(world)
    -- Viewpoint 1·3인칭에서는 UI 패스에서 진행만 시킨다 (월드 패스가 불리는지와 무관하게 돌도록)
    local persp = VIEW.isPerspective()
    if persp then
        if world then return end
    elseif world ~= R.GIB_WORLD_PASS then
        return
    end
    if #_gibs == 0 and #_mist == 0 then return end
    local scale = (world and not persp) and getCore():getZoom(0) or 1
    if persp then
        if not _gibPerspLogged then
            _gibPerspLogged = true
            print(LOG .. "gib draw skipped in perspective view (2D quads use isometric screen coords), gibs=" .. tostring(#_gibs))
        end
    elseif not _gibPassLogged then
        _gibPassLogged = true
        print(LOG .. "gib draw pass=" .. (world and "world(OnPostRender)" or "ui(OnPreUIDraw)") .. " zoom=" .. tostring(scale))
    end
    local ok, err = pcall(drawGibs, scale, not persp)
    if not ok then
        print(LOG .. "gib draw failed, gibs dropped err=" .. tostring(err))
        _gibs, _mist = {}, {}
    end
end
Events.OnPostRender.Add(function() gibPass(true) end)
Events.OnPreUIDraw.Add(function() gibPass(false) end)

-- ── 폭발 연출 ─────────────────────────────────────────────────────────────────
local function onBurst(args, zobj)
    local zid = tonumber(args["zid"])
    local x, y, zf = tonumber(args["x"]), tonumber(args["y"]), tonumber(args["z"])
    local z = zobj or findZombie(zid)
    if z then
        local k = keyOf(zid, z)
        local e = _act[k]
        if e then
            stopOn(z, e.rollSnd)
            _act[k] = nil
        end
        -- 변수를 지워야 바닐라 쓰러짐이 끝까지 돌아 시체로 바뀐다(시체는 서버가 지운다). 그동안은 그리지 않는다
        clearVars(z)
        z:setDoRender(false)
    end
    local cell = getCell()
    local home = cell and cell:getGridSquare(math.floor(x), math.floor(y), zf)
    if not home then return end
    playAt(R.SND_BURST, x, y, zf)
    playAt(R.SND_PUDDLE, x, y, zf)
    for dy = -1, 1 do
        for dx = -1, 1 do
            local sq = cell:getGridSquare(math.floor(x) + dx, math.floor(y) + dy, zf)
            if sq then addBloodSplat(sq, (dx == 0 and dy == 0) and 20 or 8) end
        end
    end
    local ok, err = pcall(puddle, x, y, zf)
    if not ok then print(LOG .. "puddle failed err=" .. tostring(err)) end
    local okG, errG = pcall(spawnGibs, x, y, zf)
    if not okG then print(LOG .. "gib spawn failed err=" .. tostring(errG)) end
    print(LOG .. "burst zid=" .. tostring(zid) .. " hidden=" .. tostring(z ~= nil) .. string.format(" at %.1f,%.1f,%d", x, y, zf))
end

R.clientHandler = function(command, args, zobj)
    args = args or {}
    if command == "Phase" then onPhase(args, zobj)
    elseif command == "Burst" then onBurst(args, zobj)
    elseif command == "Launch" then onLaunch(args, zobj)
    elseif command == "DeadSwap" then
        onDeadSwap(args, zobj)
        playAt(R.SND_SWELL, tonumber(args["x"]), tonumber(args["y"]), tonumber(args["z"]))
    elseif command == "DeadSwell" then
        playAt((tonumber(args["ms"]) or 0) <= 1500 and R.SND_SWELL_SHORT or R.SND_SWELL, tonumber(args["x"]), tonumber(args["y"]), tonumber(args["z"]))
    end
end

Events.OnServerCommand.Add(function(module, command, args)
    if module ~= R.NET then return end
    R.clientHandler(command, args, nil)
end)

Events.OnTick.Add(function()
    local tnow = getTimestampMs()
    local dt = _lastTick and math.min(tnow - _lastTick, 100) or 0
    _lastTick = tnow
    if #_swapOut > 0 then swapOutTick(tnow) end
    if tnow - _lastPuddle >= PUDDLE_TICK_MS then
        _lastPuddle = tnow
        puddleTick(tnow)
    end
    local gdt = dt * getGameTime():getTrueMultiplier()   -- 싱글 배속 때 구르는 속도도 같이 빨라지게
    local list = {}
    for k, e in pairs(_act) do list[#list + 1] = { k, e } end   -- 처리 중 _act 가 바뀐다 (SP 는 서버 응답이 바로 온다)
    for _, v in ipairs(list) do
        if _act[v[1]] == v[2] then tickOne(v[1], v[2], tnow, dt, gdt) end
    end
end)

Events.OnZombieDead.Add(function(z)
    if not z then return end
    _atkAt[z] = nil
    local k = keyOf(z:getOnlineID(), z)
    if _launch[k] then
        _launch[k] = nil
        clearLaunch(z)
        print(LOG .. "launch cancelled (died) zid=" .. tostring(z:getOnlineID()))
    end
    local e = _act[k]
    if e and e.z == z then
        stopOn(z, e.rollSnd)
        _act[k] = nil
        clearVars(z)
    end
end)

-- 저장 전에 장판을 걷는다: 모드 전용 스프라이트 오브젝트가 맵에 저장되지 않게 (싱글)
if Events.OnSave then
    Events.OnSave.Add(function()
        for i = #_puddles, 1, -1 do
            puddleRemove(_puddles[i], "save")
            table.remove(_puddles, i)
        end
    end)
end

Events.OnPlayerDeath.Add(function(p)
    if p and _slow[p] then setSlow(p, false, "died") end
end)

return R
