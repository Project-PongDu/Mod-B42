-- 컬티스트의 쥐에 맞은 플레이어를 날린다 (B42, 클라). 계획·식은 shared/KnoxCultistThrow.lua.
--
-- 맞은 사람의 클라는 맞은 순간 스스로 시작하고(T.startOwn), 다른 클라는 서버 Throw 방송을 받아 시작한다. 맞은 사람의 클라가 넘어짐 상태로 보내고(슬래머 knockLocal 과 같은 방법), 모든 클라가 같은 식으로
-- 위치와 재생 위치를 매 틱 정한다. 애니 변수는 네트워크로 안 가고, 넘어지는(bumped) 원격 플레이어는 엔진이 위치를 맞춰 주지 않기 때문이다.
--   bumped 로 갈 수 있는 상태  : 바닐라 밀려 넘어지기와 같은 순서 -> 끝나면 BumpFallAnimFinished 로 일어난다
--   그 밖(앉기·일어나는 중 등) : knockeddown -> 마지막 클립이 끝에 닿으면 일어난다
--   이미 넘어져 있을 때        : 살아 있는 플레이어가 누워 있는 동안의 상태는 bumped·knockeddown·getup 셋뿐이다 (onground 는 죽었거나 차 밑).
--                                bumped·knockeddown 은 그 상태 그대로 클립만 처음부터 다시 틀고, getup 은 knockeddown 으로 보낸다.
--                                쥐에 맞아 누운 사람도 날아가는 동작이 끝나면 스파우트에 다시 맞는다 (12-27 사용자, T.REHIT_S)
-- 노드: AnimSets/player/{bumped,knockeddown}/KnoxRat*.xml (KnoxRatThrow == 클립 이름, KnoxRat<클립>T = 재생 위치)
require "KnoxClock"
require "KnoxCultistThrow"
require "KnoxSlammer"
require "KnoxScorpia"
require "KnoxVariants/cultist_sound"
local T    = KnoxCultistThrow
local SLAM = KnoxSlammer
local LOG  = "[KnoxVariants][CultistThrow] "

local VAR = "KnoxRatThrow"
local ENTER_MS = 600      -- 이만큼 지나도 넘어짐 상태가 아니면 그만둔다
local LINGER_MS = 1500    -- 끝난 뒤 넘어짐 상태를 벗어날 때까지 클립 변수를 남겨 두는 한도
local STUCK = 1.2         -- 밀었는데도 이만큼 뒤처지면 엔진 충돌에 막힌 것으로 보고 그만 민다 (칸)

-- bumped 로 가는 전이가 없는 상태 (바닐라 actiongroups/player/*/to_bumped.xml 이 없고 to_knockeddown.xml 이 있는 것)
local KNOCKDOWN_ROUTE = {}
for _, st in ipairs({ "actions", "aim-sneak", "collide", "falling", "fishing", "fitness", "forceopendoorleft", "forceopendoorright",
    "forceopengaragedoor", "forceopenwindow", "getup", "milkanimal", "onbed", "openwindow", "petanimal", "ranged", "shearanimal",
    "sitonfurniture", "sitonground", "sitonground-sitting", "sitonground-sitting-warmhands", "smashwindow" }) do
    KNOCKDOWN_ROUTE[st] = true
end
local FALLING = { bumped = true, ["bumped-bump"] = true, knockeddown = true }

local OWN_ECHO_MS = 5000   -- 스스로 시작한 뒤 이 안에 오는 서버 방송은 같은 일의 확인이다
local _own = {}    -- [IsoPlayer] = 스스로 시작한 시각
local _act = {}    -- [IsoPlayer] = 날아가는 중인 기록
local _safe = {}   -- [IsoPlayer] = 다 일어나는 시각. 랫스웜·즉발 스웜은 이때까지 다시 맞지 않는다 (서버의 _thrown.up 과 같은 셈)
local _fly = {}    -- [IsoPlayer] = 날아가는 동작이 끝나는 시각. 스파우트는 이때부터 다시 맞는다 (서버의 _thrown.fly)

--- 날아가는 중이거나 아직 바닥에 있는지
function T.active(p)
    return _act[p] ~= nil
end

--- 날아갔다가 다 일어나는 시각 (안 날아갔으면 0). 서버는 이때까지 맞은 것을 받아 주지 않는다
function T.safeUntil(p)
    return _safe[p] or 0
end

--- 날아가는 동작이 끝나는 시각 (안 날아갔으면 0). 스파우트는 이때부터 누운 사람에게도 다시 쓴다
function T.flyUntil(p)
    return _fly[p] or 0
end

local function stateOf(p)
    return SLAM.normState(p:getCurrentActionContextStateName()) or ""
end

local function findPlayer(pid)
    local p = getPlayerByOnlineID and getPlayerByOnlineID(pid)
    if p then return p end
    for i = 0, getNumActivePlayers() - 1 do
        local q = getSpecificPlayer(i)
        if q and q:getOnlineID() == pid then return q end
    end
    return nil
end

local function setClip(p, e, clip, prog)
    p:setVariable("KnoxRat" .. clip .. "T", prog)
    if e.clip ~= clip then
        e.clip = clip
        p:setVariable(VAR, clip)
    end
end

-- 넘어짐 상태로 보낸다 (맞은 사람의 클라). 반환: 경로 이름, 못 보내면 nil
local function enterFall(p, front)
    local st = stateOf(p)
    if p:isSittingOnFurniture() or st == "sitonfurniture" then
        PlayerSitOnFurnitureState.instance():abortSitting(p)   -- 의자 점유를 먼저 푼다
        p:setKnockedDown(true)
        return "knockeddown", st
    elseif KNOCKDOWN_ROUTE[st] then
        if p:isSitOnGround() then p:setSitOnGround(false) end
        p:setKnockedDown(true)
        return "knockeddown", st
    elseif st == "knockeddown" then
        return "knockeddown", st
    elseif st == "onground" or string.find(st, "climb", 1, true) then
        return nil, st
    end
    p:clearVariable("BumpFallType")
    p:setBumpType("stagger")
    p:setBumpDone(false)
    p:setBumpFall(true)
    p:setBumpFallType(front and "pushedBehind" or "pushedFront")
    if st == "bumped" then
        -- 이미 넘어져 있다: 앞 동작이 막 끝나 일어나기로 넘어가려던 참이면 되돌린다 (bumped/to_getup.xml 의 조건)
        p:setVariable("BumpFallAnimFinished", false)
    else
        p:reportEvent("wasBumped")
    end
    return "bumped", st
end

-- 다시 맞지 않는 시각을 적는다
local function protect(p, e)
    _safe[p] = e.t0 + (e.pl.total + T.GETUP_S) * 1000
    _fly[p] = e.t0 + (e.pl.total + T.REHIT_S) * 1000
end

--- 서버 Throw 방송 (SP 는 서버 Lua 가 pobj 를 같이 넘긴다)
function T.start(a)
    local pid = tonumber(a.pid)
    local p = a.pobj or findPlayer(pid)
    if not p then
        print(LOG .. "ignored: player not on this client pid=" .. tostring(pid))
        return
    end
    if p:isLocalPlayer() and not a.own and KnoxClock.now() - (_own[p] or -OWN_ECHO_MS) < OWN_ECHO_MS then
        _own[p] = nil
        return
    end
    if p:isDead() or p:getVehicle() then
        print(LOG .. "ignored: dead or in vehicle player=" .. tostring(p:getUsername()))
        return
    end
    KnoxCultistSound.bites(p, tostring(a.kind), tonumber(a.along))
    local dx, dy = tonumber(a.dx), tonumber(a.dy)
    local front = a.side == "Front"
    local pl = T.plan(tostring(a.kind), tostring(a.side), tonumber(a.along), tonumber(a.lim))
    local e = { pl = pl, t0 = KnoxClock.now(), x0 = p:getX(), y0 = p:getY(), dx = dx, dy = dy, done = 0,
        front = front, mine = p:isLocalPlayer(), route = "remote" }
    if KnoxScorpia.isCaught(p) then   -- 스콜피아에게 꿰여 끌려오는 중: 날아가지 않고 피해만 받는다. 다시 맞는 간격은 날아갔을 때와 같다
        protect(p, e)
        print(LOG .. "not thrown: caught by scorpia player=" .. tostring(p:getUsername()) .. " kind=" .. pl.kind)
        return
    end
    local again = _act[p] ~= nil   -- 앞서 날아가 아직 누워 있다: 기록을 새로 쓰고 클립을 처음부터 다시 튼다
    local wasDown = p:isOnFloor()
    if wasDown then p:setOnFloor(false) end   -- 다시 떠오른다. 떨어지면 아래 step 이 다시 켠다
    -- 등으로 떨어지는 클립은 때린 쪽을, 배로 떨어지는 클립은 날아가는 쪽을 보고 시작한다
    if front then p:setTargetAndCurrentDirection(dx, dy) else p:setTargetAndCurrentDirection(-dx, -dy) end
    local _, clip = T.at(pl, 0)
    setClip(p, e, clip, 0)   -- 넘어짐 상태에 들어가기 전에 세워 바닐라 넘어짐 노드가 먼저 나오지 않게 한다
    local st = "-"
    if e.mine then
        e.route, st = enterFall(p, front)
        if not e.route then
            if wasDown then p:setOnFloor(true) end
            p:setVariable(VAR, "")
            print(LOG .. "skipped: cannot fall from state=" .. tostring(st) .. " player=" .. tostring(p:getUsername()))
            return
        end
    end
    _act[p] = e
    protect(p, e)
    p:playerVoiceSound("PainFromFallLow")
    print(LOG .. "start player=" .. tostring(p:getUsername()) .. " kind=" .. pl.kind .. " side=" .. pl.side .. " route=" .. e.route
        .. " state=" .. tostring(st) .. " again=" .. tostring(again) .. " wasDown=" .. tostring(wasDown)
        .. string.format(" dist=%.2f secs=%.2f from=%.2f,%.2f dir=%.2f,%.2f", pl.lim, pl.total, e.x0, e.y0, dx, dy))
end

--- 맞은 사람의 클라가 서버를 기다리지 않고 바로 시작한다 (MP). 반환: 막히는 거리 (서버와 다른 클라도 같은 값을 쓴다)
function T.startOwn(p, kind, front, dx, dy, along)
    local lim, block = T.limit(p:getX(), p:getY(), p:getZ(), dx, dy, T.reach(kind, along))
    _own[p] = KnoxClock.now()
    T.start({ own = true, pobj = p, pid = p:getOnlineID(), kind = kind, side = front and "Front" or "Back", dx = dx, dy = dy, along = along, lim = lim })
    if block then print(LOG .. "blocked by " .. tostring(block)) end
    return lim
end

local function finish(p, e, why)
    e.ended = KnoxClock.now()
    local mx, my = p:getX() - e.x0, p:getY() - e.y0
    print(LOG .. "end player=" .. tostring(p:getUsername()) .. " why=" .. why .. " route=" .. e.route
        .. string.format(" moved=%.2f/%.2f", math.sqrt(mx * mx + my * my), e.pl.lim) .. " state=" .. stateOf(p))
end

-- 이번 틱 몫을 옮긴다
local function move(p, e, want)
    if want <= e.done or e.stuck then return end
    if e.mine then
        -- 엔진 루트모션과 같은 경로로 넣어 충돌을 엔진이 처리하게 한다. 느려짐 배율은 되돌린다
        local ahead = (p:getX() - e.x0) * e.dx + (p:getY() - e.y0) * e.dy
        if e.done - ahead > STUCK then
            e.stuck = true
            print(LOG .. "stopped by collision player=" .. tostring(p:getUsername()) .. string.format(" at=%.2f want=%.2f", ahead, want))
            return
        end
        local step = (want - e.done) / math.max(1 - p:getSlowFactor(), 0.2)
        p:moveUnmodded(e.dx * step, e.dy * step)
    else
        local x, y = e.x0 + e.dx * want, e.y0 + e.dy * want
        p:setX(x)
        p:setY(y)
        p:setLastX(x)
        p:setLastY(y)
        p:setCurrentSquareFromPosition()
    end
    e.done = want
end

local function step(p, e)
    local now = KnoxClock.now()
    local st = stateOf(p)
    if e.ended then
        -- 일어나기로 넘어간 뒤에 클립 변수를 지운다 (먼저 지우면 바닐라 넘어짐 노드가 잠깐 나온다)
        if not FALLING[st] or now - e.ended > LINGER_MS then
            _act[p] = nil
            p:setVariable(VAR, "")
        end
        return
    end
    if p:isDead() or p:getVehicle() then
        finish(p, e, "dead or in vehicle")
        return
    end
    if e.mine and now - e.t0 > ENTER_MS and not FALLING[st] then
        finish(p, e, "left fall state")
        return
    end
    local s = (now - e.t0) / 1000
    local d, clip, prog = T.at(e.pl, s)
    setClip(p, e, clip, prog)
    move(p, e, d)
    if not e.landed and s >= e.pl.land then
        e.landed = true
        p:setFallOnFront(e.front)
        p:setOnFloor(true)
        p:getEmitter():playSoundImpl("FallHeavy", nil)
    end
    if s >= e.pl.total then
        if e.route ~= "knockeddown" then p:setVariable("BumpFallAnimFinished", true) end
        finish(p, e, "done")
    end
end

-- 내 플레이어: 엔진이 루트모션을 넣는 것과 같은 갱신 단계
Events.OnPlayerUpdate.Add(function(p)
    local e = _act[p]
    if e and e.mine then step(p, e) end
end)

-- 남의 플레이어: 엔진이 OnPlayerUpdate 를 부르지 않는다
Events.OnTick.Add(function()
    local list = nil
    for p, e in pairs(_act) do
        if not e.mine then
            list = list or {}
            list[#list + 1] = p
        end
    end
    if not list then return end
    for i = 1, #list do step(list[i], _act[list[i]]) end
end)
