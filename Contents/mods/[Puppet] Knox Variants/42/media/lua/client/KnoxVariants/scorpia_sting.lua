-- 스콜피아 스팅 (B42, 클라): 워닝 -> 피어스 -> 리트리브의 진행과, 찔려서 끌려오는 플레이어. 규칙·수치는 shared/KnoxScorpia.lua 머리 주석.
--
--   M.begin(e)               : 워닝을 시작한 기록 e 를 채운다 (scorpia.lua 가 부른다)
--   M.step(z, e, now, owner) : 이번 업데이트에 틀 클립. 반환: 클립, 재생 위치(0~1), 거리 섞기 값. 끝났으면 nil, 이유
--   M.ended(z, e, why, owner): 끝나거나 끊겼다. 소리를 끄고 끌려오던 내 플레이어를 놓는다
--   M.absorbs(e)             : 지금 맞아도 비틀거리지 않는 단계인지 (거두는 동안만)
--
-- 기록 e 에 붙는 값: phase = "warn" | "pierce" | "pull" | "retrieve", t0 = 워닝 시작, t1 = 피어스 시작, tr = 거두기 시작,
--   dx·dy = 쏜 방향, d = 겨눈 거리, caught = 찔린 플레이어, cap = 끌려올 거리, dragAt = 끌기 시작, freed = 풀려난 때까지 끈 시간(ms)
--
-- [찔린 사람] 바닐라 bumped 상태에 넣고 BumpFall 을 켜 둔다. 이 상태에서는 엔진이 이동과 문 열기를 막고, 피격 동작으로 가는 길이 없어서
--   다른 좀비에게 맞아도 피해만 들어온다 (actiongroups/player/bumped/to_hitreaction.xml: BumpFall 이면 안 감. 쌓인 값은 IsoPlayer.postupdate 가 지운다).
--   모드의 actiongroups 는 게임이 읽지 않으므로 전용 상태는 만들 수 없다.
--   동작은 AnimSets/player/bumped/KnoxSting_*.xml 이 KnoxStingAnim(STRING)으로 고르고 KnoxSting<이름>T(0~1)로 재생 위치를 정한다.
--   남의 플레이어도 같은 식으로 옮긴다: bumped 인 원격 플레이어는 엔진이 위치를 맞춰 주지 않는다 (IsoPlayer.updateRemotePlayer).
require "KnoxClock"
require "KnoxScorpia"
require "KnoxSlammer"
require "KnoxCultistThrow"
require "ISUI/ISUIElement"
require "TimedActions/ISTimedActionQueue"
local C     = KnoxScorpia
local SLAM  = KnoxSlammer
local THROW = KnoxCultistThrow   -- 막히는 거리 계산(T.limit)만 쓴다
local LOG   = "[KnoxVariants][Sting] "

local M = {}

local VAR        = C.VAR_CAUGHT
local WARN_SND   = 450     -- 워닝 시작부터 돌리는 소리까지 (음원 0초 = 동작 0.45초)
local THROW_SND  = 100     -- 피어스 시작부터 던지는 소리까지
local WAIT_MS    = 3000    -- 소유 클라의 피어스 알림을 이만큼 기다린다
local LATE_MS    = 1200    -- 거두기를 시작하고 이만큼 안에 "맞았다"가 오면 끌기로 바꾼다
local OVER_MS    = 2500    -- 끌기가 끝나야 할 때를 이만큼 넘기면 풀린 것으로 본다 (알림을 못 받았을 때)
local HIT_MS     = 400     -- 찔린 순간의 동작 길이
local ENTER_MS   = 600     -- 이만큼 지나도 bumped 상태가 아니면 놓는다
local LOST_MS    = 2000    -- 스콜피아가 이만큼 업데이트되지 않으면 놓는다
local STUCK      = 1.2     -- 밀었는데도 이만큼 뒤처지면 충돌에 막힌 것으로 보고 그만 민다 (칸)
local AFTER_MS   = 500     -- 풀려난 뒤 이만큼은 상호작용 키를 무시한다 (연타하던 키로 문이 열리지 않게)
local FREE_SKIP  = 120     -- 끌던 자세에서 거두기로 넘어갈 때 건너뛰는 시간. 거두기 클립의 이 시각 자세가 끌기 자세와 이어진다
-- 거두기 클립의 토막 (ms): 버티기 / 감기(거리만큼 늘인다) / 일어서기
local R_HOLD, R_REEL = 220, 1120

local _caught = {}   -- [IsoPlayer] = 끌려오는 기록
local _after  = {}   -- [IsoPlayer] = { untilMs, shoveBy, dx, dy }  풀려난 직후
local _bar    = nil  -- 연타 게이지

local function name(p) return tostring(p:getUsername()) end
local function stateOf(p) return SLAM.normState(p:getCurrentActionContextStateName()) or "" end
local function clamp(v, a, b) return math.max(a, math.min(b, v)) end

local function dist2(x0, y0, x1, y1)
    local dx, dy = x1 - x0, y1 - y0
    return math.sqrt(dx * dx + dy * dy), dx, dy
end

function M.absorbs(e) return e.phase == "retrieve" or e.freed ~= nil end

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

local function showBar(p, v)
    if _bar then return end
    local i = p:getPlayerNum()
    local w, h = 260, 58
    local x = getPlayerScreenLeft(i) + (getPlayerScreenWidth(i) - w) / 2
    local y = getPlayerScreenTop(i) + getPlayerScreenHeight(i) * 0.64
    local b = ISUIElement:new(x, y, w, h)
    b.key = getKeyName(getCore():getKey(KeybindId.INTERACT))
    b.label = getText("IGUI_KnoxVariants_sting_escape")
    b.fill = 0
    b.render = function(self)
        self:drawRect(0, 0, self.width, self.height, 0.6, 0, 0, 0)
        self:drawTextCentre("[" .. self.key .. "]  " .. self.label, self.width / 2, 9, 1, 1, 1, 1, UIFont.Medium)
        self:drawRect(12, 40, self.width - 24, 8, 0.9, 0.2, 0.2, 0.2)
        self:drawRect(12, 40, (self.width - 24) * self.fill, 8, 1, 0.94, 0.49, 0.35)
    end
    b:initialise()
    b:addToUIManager()
    _bar = b
end

local function hideBar()
    if not _bar then return end
    _bar:removeFromUIManager()
    _bar = nil
end

-- 스파이크에 꿰인다. v: mine = 내 플레이어, x0·y0 = 맞은 자리, dx·dy = 스콜피아 쪽 방향, cap = 끌려올 거리, dragAt = 끌기 시작
local function catch(p, z, v)
    _after[p] = nil
    _caught[p] = v
    v.t0, v.z, v.done, v.keys = KnoxClock.now(), z, 0, 0
    v.pullMs = C.stingPullMs(v.cap)
    if v.mine then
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
        p:playerVoiceSound("PainFromFallHigh")
    end
    p:setTargetAndCurrentDirection(v.dx, v.dy)
    setClip(p, v, "Hit", 0)
    print(LOG .. "caught player=" .. name(p) .. " zid=" .. tostring(z:getOnlineID()) .. " mine=" .. tostring(v.mine) .. " from=" .. tostring(v.from)
        .. string.format(" at=%.2f,%.2f dir=%.2f,%.2f cap=%.2f pull=%dms", v.x0, v.y0, v.dx, v.dy, v.cap, math.floor(v.pullMs)))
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
        hideBar()
        p:setBumpDone(true)
        p:setBumpType("")
        p:setDefaultState()
        p:setBannedAttacking(false)
        p:setIgnoreAimingInput(false)
        _after[p] = { untilMs = now + AFTER_MS, shoveBy = shove and now + AFTER_MS or nil, dx = v.dx, dy = v.dy }
    end
    print(LOG .. "released player=" .. name(p) .. " why=" .. why .. " mine=" .. tostring(v.mine) .. " keys=" .. v.keys
        .. string.format(" dragged=%.2f/%.2f after=%dms", v.done, v.cap, math.floor(ms)))
    return ms
end

-- 이번 업데이트 몫을 옮긴다 (컬티스트의 날아가기와 같은 방법)
local function move(p, v, want)
    if want <= v.done or v.stuck then return end
    if v.mine then
        local ahead = (p:getX() - v.x0) * v.dx + (p:getY() - v.y0) * v.dy
        if v.done - ahead > STUCK then
            v.stuck = true
            print(LOG .. "drag stopped by collision player=" .. name(p) .. string.format(" at=%.2f want=%.2f", ahead, want))
            return
        end
        local step = (want - v.done) / math.max(1 - p:getSlowFactor(), 0.2)
        p:moveUnmodded(v.dx * step, v.dy * step)
    else
        local x, y = v.x0 + v.dx * want, v.y0 + v.dy * want
        p:setX(x)
        p:setY(y)
        p:setLastX(x)
        p:setLastY(y)
        p:setCurrentSquareFromPosition()
    end
    v.done = want
end

-- 게이지 (0~1): 끌려온 시간 + 연타
local function gauge(v, x) return x / v.pullMs + v.keys * C.STING_KEY end

local function stepCaught(p, v)
    local now = KnoxClock.now()
    local st = stateOf(p)
    if v.mine then
        local z, why = v.z, nil
        if p:isDead() or p:isDeathDragDown() then why = "dead"   -- isDeathDragDown: 물려 죽는 동작을 기다리는 중. 대기 상태로 돌아가야 나온다
        elseif z:isDead() then why = "scorpia dead"
        elseif now - (v.e.seen or now) > LOST_MS then why = "scorpia lost"
        elseif st ~= "bumped" and now - v.t0 > ENTER_MS then why = "left bumped state=" .. st end
        if why then
            local ms = release(p, v, false, why)
            v.e.freed = ms
            C.sendSting(p, "StingFree", { zid = z:getOnlineID(), ms = ms, why = why })
            return
        end
    elseif p:isDead() or v.z:isDead() or now > v.dragAt + v.pullMs + OVER_MS then
        release(p, v, false, "remote over")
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
    local len = C.CLIP_MS.StingPull
    setClip(p, v, "Dragged", math.min((x % len) / len, 0.99))
    move(p, v, math.min(v.cap, C.stingMoved(x)))
    if not v.mine then return end
    local down = p:isInteractButtonDown()
    if down and not v.down then v.keys = v.keys + 1 end
    v.down = down
    local g = gauge(v, x)
    showBar(p, v)
    _bar.fill = clamp(g, 0, 1)
    if g >= 1 then
        local ms = release(p, v, true, x >= v.pullMs and "pulled all the way" or "broke free")
        v.e.freed = ms
        C.sendSting(p, "StingFree", { zid = v.z:getOnlineID(), ms = ms, why = "free" })
    end
end

-- 풀려난 직후: 대기 상태가 된 다음 업데이트에 바닐라 밀기를 한다 (IsoPlayer 가 밀기 키를 받았을 때와 같은 순서)
local function stepAfter(p, a)
    local now = KnoxClock.now()
    if a.shoveBy and not p:isDead() then
        local st = stateOf(p)
        if st ~= "bumped" then
            a.shoveBy = nil
            p:setTargetAndCurrentDirection(a.dx, a.dy)
            p:setMeleeDelay(0)
            p:setDoShove(true)
            p:setDoGrapple(false)
            p:setIsAiming(false)
            p:AttemptAttack(0)
            print(LOG .. "shove off player=" .. name(p) .. " state=" .. st)
        elseif now > a.shoveBy then
            a.shoveBy = nil
            print(LOG .. "shove skipped player=" .. name(p) .. " state=" .. st)
        end
    end
    if now >= a.untilMs then
        _after[p] = nil
        p:setIgnoreContextKey(false)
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

Events.OnPlayerDeath.Add(function() hideBar() end)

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
local function canBeHit(p, z)
    if p:isDead() then return false, "dead" end
    if p:getVehicle() then return false, "in vehicle" end
    if p:isGhostMode() then return false, "ghost" end
    if math.abs(p:getZ() - z:getZ()) > 0.3 then return false, "other floor" end
    if C.isCaught(p) then return false, "already caught" end
    local st = stateOf(p)
    if p:isOnFloor() or (p:isBumped() and p:isBumpFall()) or st == "knockeddown" or st == "getup" then return false, "down" end
    if string.find(st, "climb", 1, true) then return false, "climbing" end
    return true, nil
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
                print(LOG .. "strike zid=" .. tostring(z:getOnlineID()) .. " player=" .. name(p) .. " result=" .. (ok and "hit" or why)
                    .. string.format(" aim=%.2f,%.2f off=%.2f", tx, ty, off))
            end
            if ok then
                local d, dx, dy = dist2(p:getX(), p:getY(), z:getX(), z:getY())
                d = math.max(d, 0.01)
                dx, dy = dx / d, dy / d
                local want = clamp(d - C.STING_STOP, 0, C.STING_DRAG)
                local cap, wall = want, nil
                if want > 0 then cap, wall = THROW.limit(p:getX(), p:getY(), p:getZ(), dx, dy, want) end
                if wall then print(LOG .. "drag path blocked at " .. tostring(wall) .. string.format(" cap=%.2f/%.2f", cap, want)) end
                e.caught, e.cap, e.d, e.dx, e.dy, e.dragAt = p, cap, d, -dx, -dy, e.t1 + C.CLIP_MS.StingPierce
                catch(p, z, { mine = true, e = e, x0 = p:getX(), y0 = p:getY(), dx = dx, dy = dy, cap = cap, dragAt = e.dragAt })
                C.sendSting(p, "StingHit", { zid = z:getOnlineID(), x = p:getX(), y = p:getY(), dx = dx, dy = dy, d = d, cap = cap })
                return
            end
        end
    end
end

-- ── 진행 ────────────────────────────────────────────────────────────────────
--- 소유 클라: 지금 쓸 수 있는 표적과 거리. 없으면 nil, 이유(로그에 남길 만한 것만)
function M.targetOf(z)
    local t = z:getTarget()
    if not t or not instanceof(t, "IsoPlayer") or t:isDead() or t:getVehicle() then return nil end
    if math.floor(t:getZ()) ~= math.floor(z:getZ()) then return nil end
    local d, dx, dy = dist2(z:getX(), z:getY(), t:getX(), t:getY())
    if d < C.STING_MIN or d > C.STING_MAX then return nil end
    if C.isCaught(t) or t:isOnFloor() then return nil, "target down or caught" end
    dx, dy = dx / d, dy / d
    if C.spikeReach(z:getX(), z:getY(), z:getZ(), dx, dy, d) < d then return nil, "wall in the way" end
    return t, d, dx, dy
end

function M.begin(e)
    e.phase, e.seen = "warn", e.t0
end

-- 피어스를 시작한다 (dx, dy) 쪽으로 d 칸
function M.fire(z, e, dx, dy, d)
    e.phase, e.t1, e.dx, e.dy, e.d = "pierce", KnoxClock.now(), dx, dy, d
    print(LOG .. "pierce zid=" .. tostring(z:getOnlineID()) .. string.format(" dir=%.2f,%.2f d=%.2f", dx, dy, d))
end

-- 소유 클라: 워닝이 끝났다. 표적이 지금 서 있는 자리로 고정하고 쏜다. 반환: 쏘지 못하는 이유
local function aim(z, e)
    local t = z:getTarget()
    if not t or not instanceof(t, "IsoPlayer") or t:isDead() then return "no target" end
    if math.floor(t:getZ()) ~= math.floor(z:getZ()) then return "target on other floor" end
    local d, dx, dy = dist2(z:getX(), z:getY(), t:getX(), t:getY())
    d = math.max(d, 0.01)
    dx, dy = dx / d, dy / d
    d = math.min(d, C.STING_MAX)
    local reach = C.spikeReach(z:getX(), z:getY(), z:getZ(), dx, dy, d)
    if reach < d then print(LOG .. "spike blocked zid=" .. tostring(z:getOnlineID()) .. string.format(" at %.1f of %.1f tiles", reach, d)) end
    M.fire(z, e, dx, dy, reach)
    if isClient() then C.sendSting(getPlayer(), "StingPierce", { zid = z:getOnlineID(), dx = dx, dy = dy, d = reach }) end
    return nil
end

local function reel(z, e, now, from)
    hush(z, e, "StingPull")
    e.phase, e.tr = "retrieve", now - from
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
        if el >= C.STING_HIT_MS and not e.struck then
            e.struck = true
            if not e.caught then strike(z, e) end
        end
        if el < C.CLIP_MS.StingPierce then
            return "StingPierce", el / C.CLIP_MS.StingPierce, C.stingReach("StingPierce", e.d)
        end
        if e.caught then
            e.phase = "pull"
        else
            reel(z, e, now, 0)
        end
    end
    if e.phase == "pull" then
        local x = math.max(0, now - e.dragAt)
        if e.freed == nil and x > C.stingPullMs(e.cap) + OVER_MS then e.freed = x end
        if e.freed == nil then
            local len = C.CLIP_MS.StingPull
            local n = math.floor(x / len)
            if n ~= e.pulls then
                e.pulls = n
                sound(z, e, "StingPull")
            end
            e.left = e.d - math.min(e.cap, C.stingMoved(x))
            return "StingPull", math.min(x / len - n, 0.999), C.stingReach("StingPull", e.left)
        end
        e.d = e.d - math.min(e.cap, C.stingMoved(e.freed))
        reel(z, e, now, FREE_SKIP)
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
    if v and v.e == e then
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
        e.caught, e.cap, e.d, e.dx, e.dy, e.dragAt = p, cap, d, -dx, -dy, at
    end
    catch(p, z, { mine = false, e = e or {}, x0 = tonumber(a.x), y0 = tonumber(a.y), dx = dx, dy = dy, cap = cap, dragAt = at })
end

function M.onFree(z, e, a)
    local p = findPlayer(tonumber(a.pid))
    if not p or p:isLocalPlayer() then return end
    if e and e.caught == p then e.freed = tonumber(a.ms) end
    local v = _caught[p]
    if v then release(p, v, false, "remote " .. tostring(a.why)) end
end

return M
