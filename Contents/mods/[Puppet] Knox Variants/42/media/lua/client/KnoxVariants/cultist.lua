-- 컬티스트 클라 로직 (B42). 규칙·클립·쥐 모형 설명은 shared/KnoxCultist.lua 머리 주석.
--
-- 스킬 판단은 서버(server/KnoxCultistServer.lua)가 하고, 이 파일은 서버 방송을 받아 동작을 재생하고 좀비를 움직인다:
--   Play       { zid, seq, dx, dy, x2, y2, z2, dx2, dy2 } : 동작 클립 재생. (dx, dy) 를 보고 선다. vanish 는 (x2, y2, z2) 로 순간이동하고 (dx2, dy2) 를 본다
--   VanishDest { zid, x2, y2, z2, dx2, dy2 }              : 소유 클라가 잠기는 순간에 고쳐 정한 도착 자리
--   WaveAim    { zid, x, y, dx, dy }                      : 랫스웜 쥐가 나가는 순간에 정해진 자리와 방향
--   Field      { zid } : 이 컬티스트의 쥐 장판이 켜져 있다. 이 클라에 없으면 만든다 / FieldOff { zid } : 끈다
--   Spout      { zid, x, y, z, dx, dy }                   : 그 자리에서 쥐기둥이 솟는다 (cultist_ratfield.lua)
--   SpoutCancel { zid }                                   : 솟기 전에 맞아서 취소됐다
--   DeadPlay   { zid }                                   : 한 방에 죽었다. 죽어 가는 몸에 너바나 동작을 튼다 (onDeadPlay)
--   Cancel     { zid, seq }                              : 방송했던 스킬이 취소됐다. death = 죽는 중이라 하던 스킬을 모두 멈춘다
--   Throw      { pid, kind, side, dx, dy, along, lim }    : 맞은 플레이어를 날린다 (cultist_throw.lua)
-- 소유 클라만 하는 일: 이동 고정, 순간이동, 장판이 깔린 동안의 감각, 표적·소리 알리기(Aggro),
--   두리번거리기 -> 기도, 물기 -> 랫 스파우트 바꿔치기(Started)
-- SP 는 서버 코드가 C.onServerCommand 를 직접 부른다.
--   M.play(z, seq, opts) : 동작 클립을 순서대로 재생한다 (seq = C.SEQ 의 이름)
--   M.update(z)          : variants.lua applyVariant 가 컬티스트마다 매 좀비 업데이트에 부른다
--   소환은 client/KnoxSpawnMenu.lua 의 우클릭 메뉴에서 한다
require "KnoxClock"
require "KnoxCultist"
require "KnoxSlammer"
require "KnoxVariants/cultist_sound"
local C    = KnoxCultist
local SLAM = KnoxSlammer
local LOG  = "[KnoxVariants][Cultist] "

local M = {}

local _seq = {}   -- [키] = { z, name, list, i, t0, held, dx, dy, dest }  재생 중인 동작
local _sense = {} -- [키] = 다음 감각 판정 시각
local _aggro = {} -- [키] = { p, untilMs }  소유 클라가 아는 표적. 엔진은 강제로 찾은 표적을 바로 버리므로(기억 시간이 안 늘어난다) 따로 기억한다
local _wallNext = {} -- [키] = 두드리기 대신 쓰는 스파우트를 다시 시작할 수 있는 시각 (서버가 앞의 것을 끝낸 뒤)
local _noStrike = {} -- [키] = 이때까지 스파우트를 새로 시작하지 않는다 (맞아서 끊긴 뒤)
local _ready = {} -- [키] = 배니시를 다시 쓸 수 있는 시각 (서버 쿨타임의 사본. 없으면 쓸 수 있다)
local _struck = {} -- [키] = { p, dest }  방금 맞았다: 다음 업데이트에서 비틀거림 대신 배니시로 바꾼다
local _sound = {} -- [키] = { x, y, z }  소리가 난 자리. 기도하는 동안 길이 지워지므로 끝난 뒤 다시 간다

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

local function clearAnim(z)
    z:setVariable(C.VAR_ANIM, "")
end

-- 진단: 죽는 동작이 화면에 실제로 나오는지. 동작을 시작하고 0.4초·2초 뒤에 그 좀비가 재생 중인 클립 이름과 가중치를 남긴다.
-- 상태 이름만으로는 Death 노드가 바닐라 클립(쓰러짐 등)을 덮었는지 알 수 없다. tracks 에 Zombie_KnoxCultist_Death 가 1.00 근처면 나온 것이다
local _trackLog = {}   -- { z, at, t0, tag }
local function tracksOf(z)
    local parts = {}
    for i = 0, 5 do
        local ok, name = pcall(function() return z:dbgGetAnimTrackName(0, i) end)
        if not ok then return "error:" .. tostring(name) end
        if name == nil or name == "" then break end
        local okW, w = pcall(function() return z:dbgGetAnimTrackWeight(0, i) end)
        parts[#parts + 1] = tostring(name) .. "=" .. (okW and string.format("%.2f", w) or "?")
    end
    if #parts == 0 then return "none" end
    return table.concat(parts, ",")
end
local function logTracksLater(z, tag)
    local t = KnoxClock.now()
    _trackLog[#_trackLog + 1] = { z = z, at = t + 400, t0 = t, tag = tag }
    _trackLog[#_trackLog + 1] = { z = z, at = t + 2000, t0 = t, tag = tag }
end
Events.OnTick.Add(function()
    if #_trackLog == 0 then return end
    local t, keep = KnoxClock.now(), {}
    for i = 1, #_trackLog do
        local e = _trackLog[i]
        if t < e.at then
            keep[#keep + 1] = e
        else
            local z = e.z
            print(LOG .. "death tracks zid=" .. tostring(z:getOnlineID()) .. " kind=" .. e.tag .. " at=" .. tostring(t - e.t0) .. "ms state="
                .. tostring(SLAM.normState(z:getCurrentActionContextStateName())) .. " dead=" .. tostring(z:isDead())
                .. " corpse=" .. tostring(z:isOnDeathDone()) .. " var=" .. tostring(z:getVariableString(C.VAR_ANIM)) .. " tracks=" .. tracksOf(z))
        end
    end
    _trackLog = keep
end)

-- 아직 유효한 표적
local function aggroOf(k)
    local a = _aggro[k]
    if a and KnoxClock.now() < a.untilMs and C.validPlayer(a.p) then return a.p end
    return nil
end

-- 두리번거리는 상태를 끝낸다: 그 상태는 클립이 끝났다는 이벤트로만 빠져나간다 (actiongroups/zombie/turnalerted/to_walktoward.xml)
local function endLookAround(z)
    z:reportEvent("ActiveAnimFinishing")
end

-- 동작이 끝난 뒤 다시 쫓게 한다. 표적이 없으면 소리가 난 자리로 간다
local function resume(z, k)
    local p, s = aggroOf(k), _sound[k]
    if z:getTarget() == nil and p then z:setTarget(p) end
    if z:getTarget() == nil and s then
        z:pathToSound(s.x, s.y, s.z)
        z:changeState(WalkTowardState.instance())
        return stateOf(z), "sound"
    end
    if stateOf(z) == "turnalerted" then
        endLookAround(z)
        if p then
            z:pathToCharacter(p)
            z:changeState(WalkTowardState.instance())
            return "turnalerted", "walktoward"
        end
    end
    return SLAM.resumeVanilla(z)
end

-- 맞아서 비틀거리는 상태를 바로 끝낸다. staggerback 은 타이머, hitreaction 은 클립이 끝났다는 이벤트로 빠져나간다
-- (actiongroups/zombie/staggerback/to_idle.xml, hitreaction/to_idle.xml)
local function endStagger(z)
    z:setStateEventDelayTimer(0)
    z:reportEvent("ActiveAnimFinishing")
end

-- 어깨빵 막기: 달리는 플레이어와 몸이 부딪히면 엔진이 좀비의 BumpType 을 세워 (IsoMovingObject 의 몸 충돌 처리) bumped 상태로 보내고,
-- 하던 동작 대신 비틀거리는 클립이 나온다. 스킬 중에는 그 상태를 바로 끝내고 스킬은 끊지 않는다 (슬래머 돌진의 suppress 와 같은 조치).
-- 빠져나오는 한두 프레임에도 스킬 클립이 보이도록 AnimSets/zombie/bumped 에도 컬티스트 노드를 둔다
local function endBump(z)
    z:setBumpType("")
    z:setBumpDone(true)
    SLAM.finishBump(z)
end

local _dying = {} -- 죽는 동작이 끝나고 서버의 사망 통지를 기다리는 컬티스트 { z, untilMs }
-- [키] = { untilMs, played, forced }  체력이 다했다는 통지를 받았다. 죽을 때까지 남겨 새 동작을 막는다.
-- 너바나 동작이 시작되기 전(played 가 서기 전)에는 맞지 않게 하고, 넘어져 있으면 소유 클라가 바로 일으켜 세운다
local _deathWait = {}
local PINNED_MS = 600   -- 죽는 중인데 이만큼 계속 밟혀 있으면 못 일어나는 것으로 본다
-- 한 방에 죽은 컬티스트 { z, name = "death", t0 }: 죽어 가는 몸에 너바나 동작을 틀고, 끝나면 시체로 바꾼다 (onDeadPlay, 아래 OnTick)
local _deadPlay = {}

-- 랫스웜 조준 (소유 클라). 준비하는 동안 표적을 따라보다가, 첫 쥐가 나가는 순간의 방향으로 고정하고 서버에 알린다.
-- MP 는 다른 클라에 전해질 시간만큼(C.HIT_LEAD_MS) 먼저 고정한다. now = true 면 바로 고정 (동작이 끊겼을 때)
local function aimWave(e, now)
    if not e.aimAt or e.aimed then return end
    local z, p = e.z, e.target
    if C.validPlayer(p) then
        local dx, dy = p:getX() - z:getX(), p:getY() - z:getY()
        local d = math.sqrt(dx * dx + dy * dy)
        if d > 0.1 then e.dx, e.dy = dx / d, dy / d end
    end
    if not now and KnoxClock.now() < e.aimAt then
        KnoxCultistRatField.aim(z, e.dx, e.dy)
        return
    end
    e.aimed = true
    local x, y = z:getX(), z:getY()
    KnoxCultistRatField.aim(z, e.dx, e.dy, x, y)
    print(LOG .. "swarm aimed zid=" .. tostring(z:getOnlineID()) .. string.format(" dir=%.2f,%.2f", e.dx, e.dy) .. " cut=" .. tostring(now == true))
    if isClient() then
        sendClientCommand(getPlayer(), C.NET, "Aim", { zid = z:getOnlineID(), x = x, y = y, dx = e.dx, dy = e.dy })
    elseif KnoxCultistServer then
        KnoxCultistServer.aim(z, x, y, e.dx, e.dy)
    end
end

-- 배니시 도착 자리 (소유 클라). 콜랩스 동안 상대가 움직이는 속도를 재다가, 몸이 다 잠길 때 마지막으로 정하고 서버에 알린다.
-- 서버가 정하면 상대 위치가 뒤처져 있고, 드러나기까지 약 2초 동안 뛰어간 거리만큼 멀리 나온다
local function aimVanish(e, el)
    if not e.dest or e.placed or e.i ~= 1 then return end
    local p, z, t = e.target, e.z, KnoxClock.now()
    if not C.validPlayer(p) then return end
    local x, y = p:getX(), p:getY()
    local s = e.track
    if not s then
        e.track = { x = x, y = y, t = t, vx = 0, vy = 0 }
        return
    end
    if t - s.t >= 300 then
        local dt = (t - s.t) / 1000
        s.vx, s.vy, s.x, s.y, s.t = (x - s.x) / dt, (y - s.y) / dt, x, y, t
    end
    if el < C.CLIP_MS.VanishCollapse - (isClient() and C.HIT_LEAD_MS or 0) then return end
    e.placed = true
    local lx, ly = s.vx * C.VANISH_LEAD_S, s.vy * C.VANISH_LEAD_S
    local l = math.sqrt(lx * lx + ly * ly)
    if l > C.VANISH_LEAD_MAX then lx, ly = lx * C.VANISH_LEAD_MAX / l, ly * C.VANISH_LEAD_MAX / l end
    local ms = getTimestampMs()
    local d, searched = C.pickDest(z:getX(), z:getY(), z:getZ(), x, y, p:getZ(), x + lx, y + ly)
    if not d then
        print(LOG .. "vanish keeps place zid=" .. tostring(z:getOnlineID()) .. " searched=" .. tostring(searched))
        return
    end
    local dx, dy = x + lx * 0.5 - d.x, y + ly * 0.5 - d.y
    local n = math.max(math.sqrt(dx * dx + dy * dy), 0.01)
    local a = { zid = z:getOnlineID(), x2 = d.x, y2 = d.y, z2 = d.z, dx2 = dx / n, dy2 = dy / n }
    e.dest = a
    KnoxCultistRatField.setDest(z, a)
    print(LOG .. "vanish aimed zid=" .. tostring(z:getOnlineID()) .. string.format(" to=%.1f,%.1f player=%.1f,%.1f dist=%.1f speed=%.1f searched=%d ms=%d",
        d.x, d.y, x, y, math.sqrt((d.x - x) * (d.x - x) + (d.y - y) * (d.y - y)), math.sqrt(s.vx * s.vx + s.vy * s.vy), searched, getTimestampMs() - ms))
    if isClient() then
        sendClientCommand(getPlayer(), C.NET, "VanishDest", a)
    elseif KnoxCultistServer then
        KnoxCultistServer.vanishDest(z, a.x2, a.y2, a.z2, a.dx2, a.dy2)
    end
end

local function finish(k, e, why)
    if why ~= "done" then KnoxCultistSound.skillCut(e) end
    if e.z and not e.z:isDead() and e.name ~= "death" then aimWave(e, true) end
    _seq[k] = nil
    local z = e.z
    if z and e.name == "death" then
        -- 엎드린 자세로 멈춰 두고 사망 통지를 기다린다 (Events.OnTick 아래쪽)
        C.endImmune(z)
        z:setFallOnFront(true)
        z:setOnFloor(true)
        _dying[#_dying + 1] = { z = z, untilMs = KnoxClock.now() + 6000 }
        print(LOG .. "death clip end zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why))
        return
    end
    if z then
        clearAnim(z)
        if e.immune then C.endImmune(z) end
    end
    local how = "-"
    if e.held and z and not z:isDead() and not z:isOnFloor() and not z:isKnockedDown() and SLAM.resumeVanilla then
        local raw, h = resume(z, k)
        how = tostring(raw) .. " -> " .. tostring(h)
    end
    print(LOG .. "play end zid=" .. tostring(z and z:getOnlineID()) .. " seq=" .. tostring(e.name)
        .. " why=" .. tostring(why) .. " held=" .. tostring(e.held) .. " resume=" .. how)
end

-- 물 만큼 붙었는데 아직 스파우트를 못 쓰는 동안: 바닐라 물기 동작 대신 상대를 보고 서 있는다 (소유 클라).
-- 자세는 대기 자세와 같은 Strike 클립의 끝이다. 서버에는 알리지 않고, 다른 스킬이 오면 바로 비킨다 (M.play)
local WAIT_REACH = 1.6    -- 상대가 이보다 멀어지면 다시 쫓는다 (칸)
local function startWait(z, k, p, untilMs)
    _seq[k] = { z = z, name = "wait", list = C.SEQ.strike, i = 1, t0 = KnoxClock.now(), held = false, target = p, untilMs = untilMs }
    z:setVariable(C.progressVar("Strike"), 1)   -- 다음 업데이트를 기다리면 한 프레임 물기 동작이 보인다
    z:setVariable(C.VAR_ANIM, "Strike")
end

local function stepWait(z, k, e)
    if e.wall then
        -- 두드리기(thump) 대신 서 있는 중: 상대가 없다. 다음 스파우트를 쓸 수 있을 때까지 보던 쪽을 본다
        if KnoxClock.now() >= e.untilMs or not isOwner(z) or z:isOnFloor() or z:isKnockedDown() or stateOf(z) ~= "thump" then
            finish(k, e, "done")
            return
        end
        z:setVariable(C.progressVar("Strike"), 1)
        if z:getVariableString(C.VAR_ANIM) ~= "Strike" then z:setVariable(C.VAR_ANIM, "Strike") end
        if SLAM.holdAI and SLAM.holdAI(z) then e.held = true end
        return
    end
    local p, st = e.target, stateOf(z)
    local dx, dy = p:getX() - z:getX(), p:getY() - z:getY()
    local d = math.sqrt(dx * dx + dy * dy)
    if KnoxClock.now() >= e.untilMs or not isOwner(z) or not C.validPlayer(p) or d > WAIT_REACH
        or z:isOnFloor() or z:isKnockedDown() or not C.HOLD_STATES[st or ""] then
        finish(k, e, "done")
        return
    end
    z:setVariable(C.progressVar("Strike"), 1)
    if z:getVariableString(C.VAR_ANIM) ~= "Strike" then z:setVariable(C.VAR_ANIM, "Strike") end
    if SLAM.holdAI and SLAM.holdAI(z) then e.held = true end
    if d > 0.05 then z:setForwardDirection(dx / d, dy / d) end
end

--- 동작 재생을 시작한다. opts.dx, opts.dy = 재생하는 동안 볼 방향(랫스웜). 반환: 시작했으면 true
function M.play(z, name, opts)
    local list = C.SEQ[name]
    if not z or not list then
        print(LOG .. "play rejected: unknown seq=" .. tostring(name))
        return false
    end
    local k = zkey(z)
    if _seq[k] and _seq[k].name == "wait" then finish(k, _seq[k], "done") end
    local death = name == "death"
    if death and _seq[k] then finish(k, _seq[k], "dying") end   -- 하던 동작을 끊고 바로 죽는 동작으로
    local force = name == "vanish" and opts ~= nil and tonumber(opts.force) == 1   -- 맞았거나 너무 붙어서 쓰는 배니시
    if force and not z:isOnFloor() and not z:isKnockedDown() then
        KnoxCultistRatField.cancelWave(z)
        if _seq[k] then
            _seq[k].aimed = true   -- 안 나간 파도는 쏘지 않는다
            finish(k, _seq[k], "vanish cuts in")
        end
    end
    if _seq[k] then
        print(LOG .. "play rejected: busy zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(_seq[k].name))
        return false
    end
    local st = stateOf(z)
    if z:isDead() or z:isOnFloor() or z:isKnockedDown() or not (death or C.HOLD_STATES[st or ""] or (force and C.STAGGER_STATES[st or ""])) then
        print(LOG .. "play rejected: state=" .. tostring(st) .. " onFloor=" .. tostring(z:isOnFloor())
            .. " zid=" .. tostring(z:getOnlineID()))
        return false
    end
    _seq[k] = { z = z, name = name, list = list, i = 1, t0 = KnoxClock.now(), held = false,
        dx = opts and tonumber(opts.dx), dy = opts and tonumber(opts.dy) }
    local e = _seq[k]
    if (name == "swarm" or name == "swarmOnly") and e.dx and e.dy and isOwner(z) then
        e.target = opts.pobj or (opts.pid and getPlayerByOnlineID(tonumber(opts.pid)))
        e.aimAt = e.t0 + (C.DASH_OUT_A_S - (name == "swarmOnly" and C.SNAP_SKIP_S or 0)) * 1000 - (isClient() and C.HIT_LEAD_MS or 0)
    end
    if death then
        -- 비틀거리는 중이어도 시작하고 끊기지 않는다. 노드가 그 상태 폴더들에도 있다
        e.immune, e.force = true, true
        C.keepImmune(z)
    end
    if name == "vanish" then
        e.immune = true
        C.keepImmune(z)
        if opts and tonumber(opts.x2) then e.dest = opts end
        if e.dest and isOwner(z) then e.target = opts.pobj or (opts.pid and getPlayerByOnlineID(tonumber(opts.pid))) end
        if C.STAGGER_STATES[st or ""] then endStagger(z) end
        _ready[k] = e.t0 + C.seqMs("vanish") + C.BUSY_PAD_MS + C.VANISH_COOLDOWN_MS
        if force then e.pinX, e.pinY = z:getX(), z:getY() end
    end
    if name == "vanish" and not (e.dx and e.dy) then
        -- 배니시: 쥐가 몸 모양에 맞춰 붙으므로 재생하는 동안 보는 방향이 바뀌면 안 된다
        local v = z:getForwardDirection()
        e.dx, e.dy = v:getX(), v:getY()
    end
    z:setVariable(C.progressVar(list[1]), 0)
    z:setVariable(C.VAR_ANIM, list[1])
    -- 바닥을 달리는 쥐 장판 (화면 연출, cultist_ratfield.lua)
    if KnoxCultistRatField then KnoxCultistRatField.onPlay(z, name, { dx = e.dx, dy = e.dy, dest = e.dest }) end
    KnoxCultistSound.skill(z, name, e)
    print(LOG .. "play start zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(name)
        .. " clip=" .. tostring(list[1]) .. " state=" .. tostring(st) .. " owner=" .. tostring(isOwner(z))
        .. " female=" .. tostring(z:isFemale()) .. " outfit=" .. tostring(z:getOutfitName()))
    if death then logTracksLater(z, "alive") end
    return true
end

-- 배니시: 몸이 바닥 아래에 있는 동안 목적지로 옮긴다. 다른 클라에는 좀비 패킷으로 전해진다(3칸 넘게 떨어지면 바로 옮김)
local function teleport(z, d)
    local x, y, h = tonumber(d.x2), tonumber(d.y2), math.floor(tonumber(d.z2) or z:getZ())
    local sq = getCell():getGridSquare(math.floor(x), math.floor(y), h)
    if not sq then
        print(LOG .. "ERROR vanish destination not loaded zid=" .. tostring(z:getOnlineID()) .. " x=" .. tostring(x) .. " y=" .. tostring(y))
        return
    end
    local ox, oy = z:getX(), z:getY()
    local pfb = z:getPathFindBehavior2()
    if pfb then pfb:cancel() end
    z:setPath2(nil)
    -- 직전 좌표(last)까지 옮겨야 다음 업데이트의 벽 충돌 판정이 원래 자리로 되밀지 않는다 (IsoGameCharacter.teleportTo 와 같은 순서)
    z:setX(x)
    z:setY(y)
    z:setZ(h)
    z:setLastX(x)
    z:setLastY(y)
    z:setCurrent(sq)
    z:setMovingSquareNow()
    print(LOG .. "vanish teleport zid=" .. tostring(z:getOnlineID())
        .. string.format(" from=%.1f,%.1f to=%.1f,%.1f", ox, oy, x, y))
end

local function tick(z, k)
    local e = _seq[k]
    if not e then return end
    e.z = z
    KnoxCultistSound.muteGroan(z)
    if e.name == "wait" then
        stepWait(z, k, e)
        return
    end
    local clip = e.list[e.i]
    local len = C.CLIP_MS[clip]
    local el = KnoxClock.now() - e.t0
    if e.immune then C.keepImmune(z) end
    if e.pinX and e.i == 1 and el < C.STRUCK_PIN_MS then
        z:setX(e.pinX)
        z:setY(e.pinY)
        z:setNextX(e.pinX)
        z:setNextY(e.pinY)
        z:setLastX(e.pinX)
        z:setLastY(e.pinY)
    end
    aimWave(e)
    aimVanish(e, el)
    while el >= len do
        -- 끝난 클립은 끝 자세에 세워 둔다 (빠져나가는 노드가 처음 자세로 튀지 않게)
        z:setVariable(C.progressVar(clip), 1)
        e.i = e.i + 1
        e.t0 = e.t0 + len
        el = el - len
        clip = e.list[e.i]
        if not clip then
            finish(k, e, "done")
            return
        end
        len = C.CLIP_MS[clip]
        z:setVariable(C.progressVar(clip), 0)
        if clip == "VanishRise" and e.dest then
            if isOwner(z) then teleport(z, e.dest) end
            e.dx, e.dy = tonumber(e.dest.dx2), tonumber(e.dest.dy2)
            local p = e.target
            if C.validPlayer(p) then
                print(LOG .. string.format("vanish arrived playerDist=%.1f", math.sqrt((z:getX() - p:getX()) ^ 2 + (z:getY() - p:getY()) ^ 2)))
            end
        end
        print(LOG .. "clip zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(e.name) .. " -> " .. tostring(clip))
    end
    if clip == "VanishRise" and el >= 1950 and e.target and not e.shown then
        e.shown = true
        print(LOG .. string.format("vanish shown playerDist=%.1f", math.sqrt((z:getX() - e.target:getX()) ^ 2 + (z:getY() - e.target:getY()) ^ 2)))
    end
    -- 애니 변수는 다른 코드나 좀비 재로드로 지워질 수 있어 계속 세운다
    z:setVariable(C.progressVar(clip), el / len)
    if z:getVariableString(C.VAR_ANIM) ~= clip then z:setVariable(C.VAR_ANIM, clip) end
    local bst = stateOf(z)
    if bst == "bumped" then
        endBump(z)
        if not e.bumped then
            e.bumped = true
            print(LOG .. "bump suppressed zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(e.name) .. " clip=" .. tostring(clip))
        end
    else
        e.bumped = nil
        if z:isBumped() then z:setBumpType("") end   -- 아직 상태가 안 바뀌었으면 여기서 막힌다
        if e.name == "vanish" and C.STAGGER_STATES[bst or ""] then endStagger(z) end   -- 비틀거리는 상태 폴더에는 배니시 노드가 없다
    end
    if not isOwner(z) then
        e.held = false   -- 남의 소유 좀비는 고정하지 못한다 (모션만 보인다)
        return
    end
    local st = stateOf(z)
    if not e.force and (z:isOnFloor() or z:isKnockedDown() or not C.HOLD_STATES[st or ""]) then
        -- 맞아서 비틀거리거나 넘어짐 등 다른 상태로 넘어감: 바닐라가 끝내게 손을 뗀다
        e.held = false
        if e.immune or st == "bumped" then return end   -- 배니시와 어깨빵은 끊기지 않는다. 상태가 돌아오면 다시 고정한다
        finish(k, e, "interrupted state=" .. tostring(st))
        return
    end
    if SLAM.holdAI and SLAM.holdAI(z) then
        e.held = true
        if e.dx and e.dy then z:setForwardDirection(e.dx, e.dy) end   -- 랫스웜: 쥐를 보낼 방향을 본다
    elseif not e.holdFailLogged then
        e.holdFailLogged = true
        print(LOG .. "hold unavailable zid=" .. tostring(z:getOnlineID()))
    end
end

-- ── 감각 (소유 클라) ────────────────────────────────────────────────────────
-- 장판이 깔린 동안: C.SENSE_NEAR 칸 안은 무조건, C.SENSE_FAR 칸까지는 시선이 트였으면 발견한다(방향·어둠·은신 무시).
-- spotted(p, true) 는 엔진의 강제 발견이다. 보이는 동안 계속 불러 표적을 잊지 않게 한다.
-- 장판이 없을 때의 시각·청각은 variants.lua SENSES 가 고정한다.
local function playerList()
    if isClient() then return getOnlinePlayers() end
    return IsoPlayer.getPlayers()
end

local function sense(z, k)
    local list = playerList()
    if not list then return end
    local zx, zy, zz = z:getX(), z:getY(), math.floor(z:getZ())
    local best, bestD = nil, C.SENSE_FAR
    for i = 0, list:size() - 1 do
        local p = list:get(i)
        if C.validPlayer(p) then
            local dx, dy = p:getX() - zx, p:getY() - zy
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= bestD then
                local near = d <= C.SENSE_NEAR and math.floor(p:getZ()) == zz
                if near or C.lineOpen(zx, zy, zz, p:getX(), p:getY(), p:getZ()) then best, bestD = p, d end
            end
        end
    end
    if not best then return end
    local had = aggroOf(k)
    _aggro[k] = { p = best, untilMs = KnoxClock.now() + C.LOSE_MS }
    z:spotted(best, true)
    if z:getTarget() == nil then z:setTarget(best) end
    if had == nil then
        print(LOG .. "sensed zid=" .. tostring(z:getOnlineID()) .. " player=" .. tostring(best:getUsername())
            .. string.format(" dist=%.1f", bestD))
    end
    -- 엔진이 표적을 버려 멈춰 서 있으면 다시 쫓게 한다
    if not _seq[k] and stateOf(z) == "idle" and z:getCurrentState() == ZombieIdleState.instance() then
        z:pathToCharacter(best)
        z:changeState(WalkTowardState.instance())
    end
end

-- 소리에 끌려 움직이는 중인지. 서버는 이걸 모르므로 소유 클라가 알린다 (표적이 있으면 표적만으로 충분하다)
local function chasingSound(z)
    if z:getTarget() ~= nil then return false end
    local st = stateOf(z)
    if st ~= "walktoward" and st ~= "pathfind" then return false end
    local pfb = z:getPathFindBehavior2()
    return pfb ~= nil and pfb:isGoalSound()
end

local function tellStarted(z, seq, p, dx, dy)
    if isClient() then
        sendClientCommand(getPlayer(), C.NET, "Started", { zid = z:getOnlineID(), seq = seq, pid = p and p:getOnlineID() or -1, dx = dx, dy = dy })
    elseif KnoxCultistServer then
        KnoxCultistServer.started(z, seq, p, dx, dy)
    end
end

-- 소유 클라가 스스로 동작을 시작하고 서버에 알린다. 서버를 기다리면 그동안 바닐라 동작(두리번·물기)이 보인다
local function startOwn(z, k, seq, p)
    local opts = nil
    if p then
        local dx, dy = p:getX() - z:getX(), p:getY() - z:getY()
        local d = math.sqrt(dx * dx + dy * dy)
        if d > 0.01 then opts = { dx = dx / d, dy = dy / d } end
    end
    if M.play(z, seq, opts) then tellStarted(z, seq, p) end
end

-- 두드리기(thump) 대신 랫 스파우트 (12-27 사용자: 손·머리로 두드리는 동작은 아예 나오지 않는다. 물기를 스파우트로 바꾼 것과 같다).
-- 표적이 없어도 쓴다. 서버가 보는 쪽 면을 부순다 (KnoxCultistServer.S.started -> startWallSpout).
-- 서버가 앞의 스파우트를 끝낼 때까지는 휘두른 끝 자세로 서 있는다
local function startOwnWall(z, k)
    local t = KnoxClock.now()
    local at = math.max(_noStrike[k] or 0, _wallNext[k] or 0)
    if t < at then
        _seq[k] = { z = z, name = "wait", list = C.SEQ.strike, i = 1, t0 = t, held = false, wall = true, untilMs = at }
        z:setVariable(C.progressVar("Strike"), 1)
        z:setVariable(C.VAR_ANIM, "Strike")
        return
    end
    local v = z:getForwardDirection()
    local dx, dy = v:getX(), v:getY()
    if not M.play(z, "strike", { dx = dx, dy = dy }) then return end
    _wallNext[k] = t + C.seqMs("strike") + C.BUSY_PAD_MS + 50
    tellStarted(z, "strike", nil, dx, dy)
    print(LOG .. "thump replaced by spout zid=" .. tostring(z:getOnlineID()) .. string.format(" dir=%.2f,%.2f", dx, dy)
        .. " target=" .. tostring(z:getTarget() ~= nil) .. " field=" .. tostring(KnoxCultistRatField.has(z)))
end

-- 맞은 순간 (피해가 들어가기 전). 배니시를 쓸 수 있으면 적어만 두고, 피해와 맞은 반응이 정해진 뒤 다음 업데이트에서 바꾼다
local function noteStruck(z, k, p)
    local t = KnoxClock.now()
    if _struck[k] or t < (_ready[k] or 0) or not C.validPlayer(p) then return end
    if z:isDead() or z:isOnFloor() or z:isKnockedDown() then return end
    local st = stateOf(z) or ""
    if not C.HOLD_STATES[st] and not C.STAGGER_STATES[st] then return end
    local w = { p = p }
    if isOwner(z) then
        local x, y = p:getX(), p:getY()
        local d = C.pickDest(z:getX(), z:getY(), z:getZ(), x, y, p:getZ(), x, y)
        if not d then
            _ready[k] = t + C.VANISH_RETRY_MS   -- 갈 자리가 없으면 그냥 비틀거린다
            return
        end
        local n = math.max(math.sqrt((x - d.x) ^ 2 + (y - d.y) ^ 2), 0.01)
        w.dest = { force = 1, pobj = p, x2 = d.x, y2 = d.y, z2 = d.z, dx2 = (x - d.x) / n, dy2 = (y - d.y) / n }
    end
    _struck[k] = w
end

-- 맞은 반응을 지우고 그 자리에 배니시를 튼다. 엔진이 비틀거림·넘어짐 상태로 넘기는 판정은 이 업데이트보다 뒤에 온다
-- (IsoZombie.update: OnZombieUpdate -> super.update). 다른 클라는 반응만 지우고 서버의 Play 를 기다린다
local function replaceStagger(z, k, w)
    local e = _seq[k]
    if z:isDead() or z:isOnFloor() or (e and e.immune) then return end
    z:setStaggerBack(false)
    z:setKnockedDown(false)
    z:setHitReaction("")
    if not w.dest then return end
    local st = stateOf(z)
    local ok = M.play(z, "vanish", w.dest)
    print(LOG .. "struck: stagger replaced by vanish zid=" .. tostring(z:getOnlineID()) .. " ok=" .. tostring(ok) .. " state=" .. tostring(st))
    if ok then tellStarted(z, "vanish", w.p) end
end

-- 스파우트가 솟기 전에 끊는다: 쥐기둥을 취소하고 휘두르던 동작도 멈춘다
local function cancelStrike(z, why)
    local k = zkey(z)
    local e = _seq[k]
    local early = e and e.name == "strike" and KnoxClock.now() - e.t0 < C.SPOUT_HIT_MS
    local cut = KnoxCultistRatField.cancelSpout(z)
    if not early and not cut then return end
    _noStrike[k] = KnoxClock.now() + C.SPOUT_BREAK_MS
    if e and e.name == "strike" then finish(k, e, why) end
end

-- 바닐라 동작을 대체한다 (소유 클라, 매 업데이트)
--   어그로가 끌렸는데 장판이 없다 -> 바로 기도 / 물기 상태(attack) -> 랫 스파우트 / 두드리기 상태(thump) -> 그 면에 랫 스파우트
local function replaceVanilla(z, k, st, tg, heard)
    if _seq[k] or not C.HOLD_STATES[st or ""] or z:isOnFloor() or z:isKnockedDown() then return end
    if not KnoxCultistRatField.has(z) and (tg or heard) then
        startOwn(z, k, "release", nil)
    elseif st == "thump" then
        startOwnWall(z, k)
    elseif KnoxCultistRatField.has(z) and st == "attack" and tg then
        -- 날아가는 동작만 끝나면 상대가 누워 있어도 바로 쓴다 (12-27 사용자. 전에는 다 일어날 때까지 기다렸다)
        local at = math.max(_noStrike[k] or 0, KnoxCultistThrow.flyUntil(tg))
        if KnoxClock.now() >= at then startOwn(z, k, "strike", tg) else startWait(z, k, tg, at) end
    end
end

-- 물기 상태를 빠져나올 때 상대가 누워 있으면 엔진이 먹기(eatbody)로 넘긴다. 살아 있는 플레이어면 되돌린다 (슬래머와 같다)
local function blockEat(z)
    local eb = z:getEatBodyTarget()
    if not eb or not instanceof(eb, "IsoPlayer") or eb:isDead() then return end
    z:setEatBodyTarget(nil, false)
    if z:getTarget() == nil then z:setTarget(eb) end
end

function M.update(z)
    local k = zkey(z)
    local dw = _deathWait[k]
    if dw then
        local cur = _seq[k]
        local tnow = KnoxClock.now()
        if z:isDead() then
            _deathWait[k] = nil
        elseif cur and cur.name == "death" then
            if not dw.played then
                dw.played = true
                dw.untilMs = tnow + C.seqMs("death") + 8000
            end
        elseif tnow >= dw.untilMs then
            _deathWait[k] = nil
            if not dw.played then
                C.endImmune(z)
                print(LOG .. "WARN death wait timed out zid=" .. tostring(z:getOnlineID()) .. " state=" .. tostring(stateOf(z)))
            end
        elseif not dw.played then
            -- 동작 전: 맞지 않게 하고 맞은 반응도 지운다 (누운 채 맞으면 바닐라가 일어나는 시간을 다시 잰다).
            -- 넘어져 있으면 바닐라의 눕는 시간(1~3초)을 건너뛰고 바로 일어나게 한다. 일어나기는 소유 클라가 정한다
            C.keepImmune(z)
            if isOwner(z) and z:isOnFloor() and z:getReanimateTimer() > 0 then
                z:setReanimateTimer(0)
                if not dw.forced then
                    dw.forced = true
                    print(LOG .. "death pending: getting up now zid=" .. tostring(z:getOnlineID()) .. " state=" .. tostring(stateOf(z)))
                end
            end
            -- 밟혀 있으면 엔진이 일으키지 않는다 (ZombieOnGroundState: isBeingSteppedOn 이면 눕는 시간을 다시 잰다). 기다려도 못 일어나므로
            -- 서버에 알려 누운 채로 바로 끝내게 한다 (01-01 영상: 밟고 서서 때리면 8초 동안 무적인 채로 안 죽었다)
            if isOwner(z) and not dw.pinTold then
                if z:isOnFloor() and z:isBeingSteppedOn() then
                    dw.pinSince = dw.pinSince or tnow
                    if tnow - dw.pinSince >= PINNED_MS then
                        dw.pinTold = true
                        print(LOG .. "death pending: stepped on, cannot get up -> telling server zid=" .. tostring(z:getOnlineID())
                            .. " state=" .. tostring(stateOf(z)) .. " waited=" .. tostring(tnow - dw.pinSince) .. "ms")
                        if isClient() then
                            sendClientCommand(getPlayer(), C.NET, "Pinned", { zid = z:getOnlineID() })
                        elseif KnoxCultistServer then
                            KnoxCultistServer.pinned(z)
                        end
                    end
                else
                    dw.pinSince = nil
                end
            end
        end
        -- played 뒤(동작 중·끝난 뒤)에는 동작 쪽이 무적을 맡는다. 끝난 뒤 무적을 걸면 서버의 사망 통지가 안 먹는다
    end
    local w = _struck[k]
    if w then
        _struck[k] = nil
        replaceStagger(z, k, w)
    end
    -- 배니시를 못 쓸 때도 맞아서 넘어지지는 않는다. 비틀거리기만 한다 (브루트·럼블러와 같은 방식).
    -- 밀치기 크리티컬은 variants.lua 의 OnWeaponHitCharacter 가 판정 전에 끈다
    if z:isKnockedDown() and not z:isOnFloor() and not z:isDead() then
        z:setKnockedDown(false)
        print(LOG .. "knockdown cancelled zid=" .. tostring(z:getOnlineID()) .. " state=" .. tostring(stateOf(z)))
    end
    tick(z, k)
    if z:isDead() then return end
    local e = _seq[k]
    if not (e and e.name == "death") then
        local fixed = C.keepStanding(z)
        if fixed then print(LOG .. "kept standing zid=" .. tostring(z:getOnlineID()) .. " was=" .. fixed) end
    end
    if isOwner(z) then blockEat(z) end
    local st = stateOf(z)
    local looking = st == "turnalerted"
    if looking then endLookAround(z) end   -- 어느 클라에서든 두리번거리지 않는다
    if not isOwner(z) then return end
    if _deathWait[k] then return end   -- 체력이 다했다: 새 동작을 시작하지 않는다 (죽는 동작이 끝난 뒤 사망 통지를 기다리는 동안에도)
    local t = KnoxClock.now()
    local tg = z:getTarget()
    if tg ~= nil and not (instanceof(tg, "IsoPlayer") and C.validPlayer(tg)) then tg = nil end
    local heard = false
    if tg then
        _sound[k] = nil
        local a = _aggro[k]
        if not a or a.p ~= tg or a.untilMs < t + 1000 then _aggro[k] = { p = tg, untilMs = t + 1000 } end
    elseif looking or chasingSound(z) then
        heard = true
        _sound[k] = { x = z:getPathTargetX(), y = z:getPathTargetY(), z = z:getPathTargetZ() }
    end
    replaceVanilla(z, k, st, tg, heard)
    if t < (_sense[k] or 0) then return end
    _sense[k] = t + C.SENSE_MS
    if KnoxCultistRatField.has(z) then sense(z, k) end
    local p = aggroOf(k)
    if not p and not heard then
        if not _seq[k] then _sound[k] = nil end
        return
    end
    if isClient() then
        sendClientCommand(getPlayer(), C.NET, "Aggro", { zid = z:getOnlineID(), pid = p and p:getOnlineID() or -1 })
    elseif KnoxCultistServer then
        KnoxCultistServer.aggro(z, p)
    end
end

-- 다른 종류로 (재)초기화될 때 남은 컬티스트 변수를 지운다 (variants.lua initVariant)
function M.clearVars(z)
    clearAnim(z)
end

Events.OnZombieDead.Add(function(z)
    local k = zkey(z)
    local e = _seq[k]
    _sense[k], _aggro[k], _sound[k], _noStrike[k], _ready[k], _struck[k] = nil, nil, nil, nil, nil, nil
    _deathWait[k] = nil
    _wallNext[k] = nil
    if not e then return end
    _seq[k] = nil
    if e.name ~= "death" then KnoxCultistSound.skillCut(e) end
    clearAnim(z)   -- 동작 도중 죽었다: 바닐라 쓰러지는 동작이 나오게
    print(LOG .. "play dropped (dead) zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(e.name))
end)

-- 죽는 동작이 끝난 컬티스트: 서버가 죽였다는 통지(엔진 패킷)가 오면 바로 시체로 바꾼다.
-- 엎드린 채로는 바닐라 상태 전이가 안 걸리는 상태(걷기 등)가 있어, 그냥 두면 엔진이 5초 뒤에야 시체를 만든다.
Events.OnTick.Add(function()
    if #_dying == 0 then return end
    local t, keep = KnoxClock.now(), {}
    for i = 1, #_dying do
        local e = _dying[i]
        local z = e.z
        if z:isDead() then
            if not z:isOnDeathDone() then z:die() end
            print(LOG .. "corpse zid=" .. tostring(z:getOnlineID()))
        elseif t >= e.untilMs then
            print(LOG .. "WARN no death from server zid=" .. tostring(z:getOnlineID()))
            z:setOnFloor(false)
            clearAnim(z)
        else
            z:setAvoidDamage(true)
            z:setVariable(C.progressVar("Death"), 1)
            if z:getVariableString(C.VAR_ANIM) ~= "Death" then z:setVariable(C.VAR_ANIM, "Death") end
            keep[#keep + 1] = e
        end
    end
    _dying = keep
end)

-- ── 서버 방송 처리 ──────────────────────────────────────────────────────────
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

-- 한 틱에 여러 번 맞아도 무적이 풀리지 않게, 맞는 순간 다시 세운다 (피해 계산보다 먼저 불린다)
-- 때린 사람의 클라는 스파우트도 여기서 바로 끊는다 (서버도 같은 이벤트로 끊고 SpoutCancel 을 방송한다)
-- 밀치기·근접 무기면 비틀거림을 배니시로 바꿀 준비를 한다 (noteStruck -> 다음 업데이트의 replaceStagger)
Events.OnWeaponHitCharacter.Add(function(attacker, target, weapon, _damage)
    if not instanceof(target, "IsoZombie") then return end
    local k = zkey(target)
    local e = _seq[k]
    if (e and e.immune) or _deathWait[k] then
        target:setAvoidDamage(true)
        return
    end
    if not C.isMeleeHit(attacker, weapon) or not C.isCultist(target) then return end
    if e and e.name == "strike" then cancelStrike(target, "hit") end
    noteStruck(target, k, attacker)
end)

local function onPlay(args)
    local z = args.zobj or findZombie(tonumber(args.zid))
    if not z then
        print(LOG .. "play ignored: cultist not loaded here zid=" .. tostring(args.zid))
        return
    end
    local seq = tostring(args.seq)
    local k = zkey(z)
    local cur = _seq[k]
    if cur and cur.name == seq then return end   -- 소유 클라가 먼저 시작해 둔 동작의 확인 (startOwn)
    if cur and not isOwner(z) and cur.name ~= seq and not cur.immune then finish(k, cur, "replaced by " .. seq) end
    if M.play(z, seq, args) or not isOwner(z) then return end
    -- 소유 클라가 시작하지 못했다: 서버가 쿨타임·장판·무적을 되돌리게 알린다
    print(LOG .. "play failed, telling server zid=" .. tostring(z:getOnlineID()) .. " seq=" .. seq)
    if isClient() then
        sendClientCommand(getPlayer(), C.NET, "Rejected", { zid = z:getOnlineID(), seq = seq })
    elseif KnoxCultistServer then
        KnoxCultistServer.rejected(z, seq)
    end
end

local function onVanishDest(args)
    local z = args.zobj or findZombie(tonumber(args.zid))
    local e = z and _seq[zkey(z)]
    if e and e.placed then return end   -- 내가 정한 자리의 방송
    if not e or e.name ~= "vanish" or (e.i ~= 1 and KnoxClock.now() - e.t0 > C.VANISH_LATE_MS) then
        print(LOG .. "vanish destination ignored (too late or not playing) zid=" .. tostring(args.zid))
        return
    end
    e.dest = args
    if e.i == 2 then e.dx, e.dy = tonumber(args.dx2), tonumber(args.dy2) end
    if KnoxCultistRatField then KnoxCultistRatField.setDest(z, args) end
end

-- 소유 클라가 정한 파도의 방향과 자리 (소유 클라에는 이미 들어가 있어 무시된다)
local function onWaveAim(args)
    local z = args.zobj or findZombie(tonumber(args.zid))
    if z then KnoxCultistRatField.aim(z, tonumber(args.dx), tonumber(args.dy), tonumber(args.x), tonumber(args.y)) end
end

local function onSpoutCancel(args)
    local z = args.zobj or findZombie(tonumber(args.zid))
    if z then cancelStrike(z, "spout cancelled") end
end

local function onCancel(args)
    local z = args.zobj or findZombie(tonumber(args.zid))
    if not z then return end
    local seq = tostring(args.seq)
    if seq == "death" then
        KnoxCultistRatField.disarm(z)
        KnoxCultistRatField.cancelSpout(z)
        KnoxCultistRatField.abortVanish(z)
        local k = zkey(z)
        if not (_seq[k] and _seq[k].name == "death") then
            _deathWait[k] = { untilMs = KnoxClock.now() + C.DEATH_GETUP_MS + 2000 }
            print(LOG .. "death pending zid=" .. tostring(z:getOnlineID()) .. " state=" .. tostring(stateOf(z))
                .. " onFloor=" .. tostring(z:isOnFloor()))
        end
        return
    end
    if seq == "vanish" then _ready[zkey(z)] = KnoxClock.now() + (tonumber(args.vl) or 1000) end
    if isOwner(z) and not args.own then return end   -- 소유 클라는 시작하지 않았거나 이미 끊었다
    local k = zkey(z)
    local e = _seq[k]
    if seq == "swarm" or seq == "swarmOnly" then KnoxCultistRatField.disarm(z)
    elseif seq == "strike" then KnoxCultistRatField.cancelSpout(z)
    elseif seq == "vanish" then KnoxCultistRatField.abortVanish(z) end
    if e and e.name == seq then finish(k, e, "cancelled by server") end
    print(LOG .. "cancelled zid=" .. tostring(z:getOnlineID()) .. " seq=" .. seq)
end

-- 한 방에 죽었다 (여유분까지 넘긴 즉사). 클라의 죽은 좀비는 쓰러지는 동작이 끝나 onground 에 들어가거나 사망 통지 5초 뒤에야
-- 시체가 된다 (ZombieOnGroundState, NetworkCharacterAI.setCorpse). 그동안 Death 노드가 바닐라 쓰러짐을 덮게 변수를 세워 둔다.
-- 죽은 몸이라 더 맞지 않고, 시체·보상은 원래 것 그대로다. 사망 통지보다 먼저 올 수도 있어 아직 살아 있어도 시작한다
local function onDeadPlay(args)
    local z = args.zobj or findZombie(tonumber(args.zid))
    if not z then
        print(LOG .. "dead play ignored: cultist not loaded here zid=" .. tostring(args.zid))
        return
    end
    for i = 1, #_deadPlay do
        if _deadPlay[i].z == z then return end
    end
    if z:isOnDeathDone() then
        print(LOG .. "dead play ignored: already a corpse zid=" .. tostring(z:getOnlineID()))
        return
    end
    local k = zkey(z)
    local cur = _seq[k]
    if cur then
        _seq[k] = nil
        if cur.name ~= "death" then KnoxCultistSound.skillCut(cur) end
    end
    local t = KnoxClock.now()
    _deathWait[k] = { untilMs = t + C.seqMs("death") + 2000, played = true }   -- 살아 있는 동안 새 동작을 시작하지 않는다
    local e = { z = z, name = "death", t0 = t }
    _deadPlay[#_deadPlay + 1] = e
    z:setVariable(C.progressVar("Death"), 0)
    z:setVariable(C.VAR_ANIM, "Death")
    local okS, errS = pcall(KnoxCultistSound.skill, z, "death", e)
    if not okS then print(LOG .. "ERROR dead play sound: " .. tostring(errS)) end
    print(LOG .. "dead play start zid=" .. tostring(z:getOnlineID()) .. " state=" .. tostring(stateOf(z))
        .. " dead=" .. tostring(z:isDead()) .. " onFloor=" .. tostring(z:isOnFloor()) .. " owner=" .. tostring(isOwner(z)))
    logTracksLater(z, "outright")
end

-- 진단: 죽는 동작이 끝난 뒤 컬티스트 시체가 실제로 생겼는지. 클라는 서버가 알려 준 칸 안 순번이 맞아야만 시체를 만들어서,
-- 어긋나면 좀비만 사라지고 시체가 안 남는다 (2027-01-01: 쥐 시체가 같은 칸에 먼저 들어와 어긋났다)
local _corpseCheck = {}   -- { zid, x, y, z, before, at }
local function cultistCorpses(x, y, h)
    local cell, n, onSq = getCell(), 0, -1
    if not cell then return "?" end
    for dy = -2, 2 do
        for dx = -2, 2 do
            local sq = cell:getGridSquare(math.floor(x) + dx, math.floor(y) + dy, h)
            local list = sq and sq:getDeadBodys()
            if list then
                for i = 0, list:size() - 1 do
                    -- 동물 시체(쥐)는 건너뛴다: 사람 몸 정보가 없어 getOutfitName 이 예외를 낸다. pcall 로 잡아도 엔진이 오류 로그를 남긴다
                    local b = list:get(i)
                    if not b:isAnimal() and C.isCultist(b) then n = n + 1 end
                end
                if dx == 0 and dy == 0 then onSq = sq:getStaticMovingObjects():size() end
            end
        end
    end
    return tostring(n) .. "/sq" .. tostring(onSq)
end
Events.OnTick.Add(function()
    if #_corpseCheck == 0 then return end
    local t, keep = KnoxClock.now(), {}
    for i = 1, #_corpseCheck do
        local c = _corpseCheck[i]
        if t < c.at then
            keep[#keep + 1] = c
        else
            local ok, after = pcall(cultistCorpses, c.x, c.y, c.z)
            print(LOG .. "dead play corpse check zid=" .. tostring(c.zid) .. " cultistCorpses/objectsOnSquare before=" .. tostring(c.before)
                .. " after=" .. tostring(after) .. (ok and "" or " (ERROR)"))
        end
    end
    _corpseCheck = keep
end)

Events.OnTick.Add(function()
    if #_deadPlay == 0 then return end
    local t, keep, len = KnoxClock.now(), {}, C.CLIP_MS.Death
    for i = 1, #_deadPlay do
        local e = _deadPlay[i]
        local z = e.z
        local el = t - e.t0
        if z:isOnDeathDone() then
            -- 엔진이 먼저 시체로 바꿨다 (누운 상태였거나 Death 노드가 없는 상태를 거쳤다)
            KnoxCultistSound.skillCut(e)
            print(LOG .. "dead play cut: corpse made early zid=" .. tostring(z:getOnlineID()) .. " after=" .. tostring(el)
                .. "ms lastState=" .. tostring(e.state))
        elseif el >= len then
            z:setVariable(C.progressVar("Death"), 0.999)
            if z:isDead() then
                local cx, cy, ch = z:getX(), z:getY(), math.floor(z:getZ())
                local okB, before = pcall(cultistCorpses, cx, cy, ch)
                if not okB then before = "error:" .. tostring(before) end
                z:setFallOnFront(true)
                z:setOnFloor(true)
                z:die()
                _corpseCheck[#_corpseCheck + 1] = { zid = z:getOnlineID(), x = cx, y = cy, z = ch, before = before, at = t + 700 }
                print(LOG .. "dead play end, corpse zid=" .. tostring(z:getOnlineID()) .. " lastState=" .. tostring(e.state))
            else
                clearAnim(z)
                print(LOG .. "WARN dead play ended but the cultist never died here zid=" .. tostring(z:getOnlineID()))
            end
        else
            z:setVariable(C.progressVar("Death"), el / len)
            if z:getVariableString(C.VAR_ANIM) ~= "Death" then z:setVariable(C.VAR_ANIM, "Death") end
            local st = stateOf(z)
            if st ~= e.state then
                e.state = st
                print(LOG .. "dead play state zid=" .. tostring(z:getOnlineID()) .. " state=" .. tostring(st) .. " at=" .. tostring(el)
                    .. "ms dead=" .. tostring(z:isDead()) .. " onFloor=" .. tostring(z:isOnFloor()))
            end
            keep[#keep + 1] = e
        end
    end
    _deadPlay = keep
end)

local function onField(args, on)
    local z = args.zobj or findZombie(tonumber(args.zid))
    if not z or not KnoxCultistRatField then return end
    local k = zkey(z)
    local e = _seq[k]
    if on and tonumber(args.vl) and not (e and e.name == "vanish") then _ready[k] = KnoxClock.now() + tonumber(args.vl) end
    if on then KnoxCultistRatField.keep(z) else KnoxCultistRatField.stop(z) end
end

function C.onServerCommand(cmd, args)
    args = args or {}
    local ok, err = true, nil
    if cmd == "Play" then ok, err = pcall(onPlay, args)
    elseif cmd == "VanishDest" then ok, err = pcall(onVanishDest, args)
    elseif cmd == "WaveAim" then ok, err = pcall(onWaveAim, args)
    elseif cmd == "Field" then ok, err = pcall(onField, args, true)
    elseif cmd == "FieldOff" then ok, err = pcall(onField, args, false)
    elseif cmd == "Spout" then ok, err = pcall(KnoxCultistRatField.spout, args)
    elseif cmd == "SpoutCancel" then ok, err = pcall(onSpoutCancel, args)
    elseif cmd == "Cancel" then ok, err = pcall(onCancel, args)
    elseif cmd == "DeadPlay" then ok, err = pcall(onDeadPlay, args)
    elseif cmd == "Throw" then ok, err = pcall(KnoxCultistThrow.start, args)
    end
    if not ok then print(LOG .. "ERROR command " .. tostring(cmd) .. ": " .. tostring(err)) end
end

Events.OnServerCommand.Add(function(module, command, args)
    if module == C.NET then C.onServerCommand(command, args) end
end)

return M
