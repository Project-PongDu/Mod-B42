-- 컬티스트 클라 로직 (B42). 규칙·클립·쥐 모형 설명은 shared/KnoxCultist.lua 머리 주석.
--
-- 스킬 판단은 서버(server/KnoxCultistServer.lua)가 하고, 이 파일은 서버 방송을 받아 동작을 재생하고 좀비를 움직인다:
--   Play       { zid, seq, dx, dy, x2, y2, z2, dx2, dy2 } : 동작 클립 재생. (dx, dy) 를 보고 선다. vanish 는 (x2, y2, z2) 로 순간이동하고 (dx2, dy2) 를 본다
--   VanishDest { zid, x2, y2, z2, dx2, dy2 }              : 잠기기 직전에 고쳐 정한 도착 자리
--   WaveAim    { zid, x, y, dx, dy }                      : 랫스웜 쥐가 나가는 순간에 정해진 자리와 방향
--   Field      { zid } : 이 컬티스트의 쥐 장판이 켜져 있다. 이 클라에 없으면 만든다 / FieldOff { zid } : 끈다
--   Spout      { zid, x, y, z, dx, dy }                   : 그 자리에서 쥐기둥이 솟는다 (cultist_ratfield.lua)
--   Throw      { pid, kind, side, dx, dy, along, lim }    : 맞은 플레이어를 날린다 (cultist_throw.lua)
-- 소유 클라만 하는 일: 이동 고정, 순간이동, 장판이 깔린 동안의 감각, 표적·소리 알리기(Aggro),
--   두리번거리기 -> 기도, 물기 -> 랫 스파우트 바꿔치기(Started)
-- SP 는 서버 코드가 C.onServerCommand 를 직접 부른다.
--   M.play(z, seq, opts) : 동작 클립을 순서대로 재생한다 (seq = C.SEQ 의 이름)
--   M.update(z)          : variants.lua applyVariant 가 컬티스트마다 매 좀비 업데이트에 부른다
--   우클릭 메뉴 "[KV Test] Cultist" : 디버그 모드(SP) 또는 디버그 메뉴 권한(MP)일 때만 나온다.
--     소환은 client/KnoxSpawnMenu.lua 의 메뉴에서 한다
require "KnoxClock"
require "KnoxCultist"
require "KnoxSlammer"
local C    = KnoxCultist
local SLAM = KnoxSlammer
local LOG  = "[KnoxVariants][Cultist] "

local M = {}

local _seq = {}   -- [키] = { z, name, list, i, t0, held, dx, dy, dest }  재생 중인 동작
local _sense = {} -- [키] = 다음 감각 판정 시각
local _aggro = {} -- [키] = { p, untilMs }  소유 클라가 아는 표적. 엔진은 강제로 찾은 표적을 바로 버리므로(기억 시간이 안 늘어난다) 따로 기억한다
local _sound = {} -- [키] = { x, y, z }  소리가 난 자리. 기도하는 동안 길이 지워지므로 끝난 뒤 다시 간다

local TEST_RANGE = 20   -- 시험 메뉴가 컬티스트를 찾는 거리 (칸)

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

-- 맞아서 비틀거리는 상태를 바로 끝낸다. staggerback 은 타이머, hitreaction·bumped 는 클립이 끝났다는 이벤트로 빠져나간다
-- (actiongroups/zombie/staggerback/to_idle.xml, hitreaction/to_idle.xml)
local function endStagger(z)
    z:setStateEventDelayTimer(0)
    z:reportEvent("ActiveAnimFinishing")
end

local _dying = {} -- 죽는 동작이 끝나고 서버의 사망 통지를 기다리는 컬티스트 { z, untilMs }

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

local function finish(k, e, why)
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

--- 동작 재생을 시작한다. opts.dx, opts.dy = 재생하는 동안 볼 방향(랫스웜). 반환: 시작했으면 true
function M.play(z, name, opts)
    local list = C.SEQ[name]
    if not z or not list then
        print(LOG .. "play rejected: unknown seq=" .. tostring(name))
        return false
    end
    local k = zkey(z)
    local death = name == "death"
    if death and _seq[k] then finish(k, _seq[k], "dying") end   -- 하던 동작을 끊고 바로 죽는 동작으로
    local force = name == "vanish" and opts ~= nil and tonumber(opts.force) == 1   -- 맞아서 쓰는 배니시
    if force and not z:isOnFloor() and not z:isKnockedDown() then
        KnoxCultistRatField.cancelWave(z)
        if _seq[k] then
            _seq[k].aimed = true   -- 안 나간 파도는 쏘지 않는다
            finish(k, _seq[k], "struck")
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
        if C.STAGGER_STATES[st or ""] then endStagger(z) end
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
    print(LOG .. "play start zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(name)
        .. " clip=" .. tostring(list[1]) .. " state=" .. tostring(st) .. " owner=" .. tostring(isOwner(z))
        .. " female=" .. tostring(z:isFemale()) .. " outfit=" .. tostring(z:getOutfitName()))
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
    local clip = e.list[e.i]
    local len = C.CLIP_MS[clip]
    local el = KnoxClock.now() - e.t0
    if e.immune then C.keepImmune(z) end
    aimWave(e)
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
        end
        print(LOG .. "clip zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(e.name) .. " -> " .. tostring(clip))
    end
    -- 애니 변수는 다른 코드나 좀비 재로드로 지워질 수 있어 계속 세운다
    z:setVariable(C.progressVar(clip), el / len)
    if z:getVariableString(C.VAR_ANIM) ~= clip then z:setVariable(C.VAR_ANIM, clip) end
    if e.name == "vanish" and C.STAGGER_STATES[stateOf(z) or ""] then endStagger(z) end   -- 비틀거리는 상태 폴더에는 배니시 노드가 없다
    if not isOwner(z) then
        e.held = false   -- 남의 소유 좀비는 고정하지 못한다 (모션만 보인다)
        return
    end
    local st = stateOf(z)
    if not e.force and (z:isOnFloor() or z:isKnockedDown() or not C.HOLD_STATES[st or ""]) then
        -- 맞아서 비틀거리거나 넘어짐 등 다른 상태로 넘어감: 바닐라가 끝내게 손을 뗀다
        e.held = false
        if e.immune then return end   -- 배니시는 끊기지 않는다. 상태가 돌아오면 다시 고정한다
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

-- 소유 클라가 스스로 동작을 시작하고 서버에 알린다. 서버를 기다리면 그동안 바닐라 동작(두리번·물기)이 보인다
local function startOwn(z, k, seq, p)
    local opts = nil
    if p then
        local dx, dy = p:getX() - z:getX(), p:getY() - z:getY()
        local d = math.sqrt(dx * dx + dy * dy)
        if d > 0.01 then opts = { dx = dx / d, dy = dy / d } end
    end
    if not M.play(z, seq, opts) then return end
    if isClient() then
        sendClientCommand(getPlayer(), C.NET, "Started", { zid = z:getOnlineID(), seq = seq, pid = p and p:getOnlineID() or -1 })
    elseif KnoxCultistServer then
        KnoxCultistServer.started(z, seq, p)
    end
end

-- 바닐라 동작을 대체한다 (소유 클라, 매 업데이트)
--   어그로가 끌렸는데 장판이 없다 -> 바로 기도 / 물기 상태(attack) -> 랫 스파우트
local function replaceVanilla(z, k, st, tg, heard)
    if _seq[k] or not C.HOLD_STATES[st or ""] or z:isOnFloor() or z:isKnockedDown() then return end
    if not KnoxCultistRatField.has(z) then
        if tg or heard then startOwn(z, k, "release", nil) end
    elseif st == "attack" and tg then
        startOwn(z, k, "strike", tg)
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
    tick(z, k)
    if z:isDead() then return end
    if isOwner(z) then blockEat(z) end
    local st = stateOf(z)
    local looking = st == "turnalerted"
    if looking then endLookAround(z) end   -- 어느 클라에서든 두리번거리지 않는다
    if not isOwner(z) then return end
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
    _sense[k], _aggro[k], _sound[k] = nil, nil, nil
    if not e then return end
    _seq[k] = nil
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
Events.OnWeaponHitCharacter.Add(function(_attacker, target, _weapon, _damage)
    if not instanceof(target, "IsoZombie") then return end
    local e = _seq[zkey(target)]
    if e and e.immune then target:setAvoidDamage(true) end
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
    if not e or e.name ~= "vanish" or e.i ~= 1 then
        print(LOG .. "vanish destination ignored (too late or not playing) zid=" .. tostring(args.zid))
        return
    end
    e.dest = args
    if KnoxCultistRatField then KnoxCultistRatField.setDest(z, args) end
end

-- 소유 클라가 정한 파도의 방향과 자리 (소유 클라에는 이미 들어가 있어 무시된다)
local function onWaveAim(args)
    local z = args.zobj or findZombie(tonumber(args.zid))
    if z then KnoxCultistRatField.aim(z, tonumber(args.dx), tonumber(args.dy), tonumber(args.x), tonumber(args.y)) end
end

local function onField(args, on)
    local z = args.zobj or findZombie(tonumber(args.zid))
    if not z or not KnoxCultistRatField then return end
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
    elseif cmd == "Throw" then ok, err = pcall(KnoxCultistThrow.start, args)
    end
    if not ok then print(LOG .. "ERROR command " .. tostring(cmd) .. ": " .. tostring(err)) end
end

Events.OnServerCommand.Add(function(module, command, args)
    if module == C.NET then C.onServerCommand(command, args) end
end)

-- ── 시험 메뉴 ────────────────────────────────────────────────────────────────
-- 바닐라 디버그 메뉴와 같은 조건(DebugContextMenu.doDebugMenu)으로만 나온다.
-- 플레이어에게서 TEST_RANGE 칸 안의 가장 가까운 컬티스트에 동작을 건다.
local function nearestCultist(p)
    local cell = getCell()
    local list = cell and cell:getZombieList()
    if not list then return nil end
    local best, bestD2 = nil, TEST_RANGE * TEST_RANGE
    for i = 0, list:size() - 1 do
        local z = list:get(i)
        if z and not z:isDead() and C.isCultist(z) then
            local dx, dy = z:getX() - p:getX(), z:getY() - p:getY()
            local d2 = dx * dx + dy * dy
            if d2 <= bestD2 then best, bestD2 = z, d2 end
        end
    end
    return best, math.sqrt(bestD2)
end

local function onTestPlay(z, name)
    local ok = M.play(z, name)
    print(LOG .. "test menu clip only seq=" .. tostring(name) .. " started=" .. tostring(ok))
end

-- 서버에 스킬을 걸어 달라고 한다 (조건·쿨다운 무시). what = "spout" | "release" | "swarm" | "snap" | "vanish" | "recall" | "clear" | "death"
local function onTestSkill(z, what, playerObj)
    print(LOG .. "test menu skill=" .. tostring(what) .. " zid=" .. tostring(z:getOnlineID()))
    if isClient() then
        sendClientCommand(playerObj, C.NET, "Test", { zid = z:getOnlineID(), what = what })
    elseif KnoxCultistServer then
        KnoxCultistServer.test(z, what, playerObj)
    end
end

local function onFillMenu(player, context, worldobjects, test)
    local playerObj = getSpecificPlayer(player)
    if not playerObj then return end
    if isClient() then
        local role = playerObj:getRole()
        if not role or not role:hasCapability(Capability.UseDebugContextMenu) then return end
    elseif not isDebugEnabled() then
        return
    end
    if test and ISWorldObjectContextMenu.Test then return true end
    local opt = context:addOption("[KV Test] Cultist", worldobjects, nil)
    local sub = ISContextMenu:getNew(context)
    context:addSubMenu(opt, sub)
    local z, d = nearestCultist(playerObj)
    if z then
        local tail = string.format(" (%.1f tiles away)", d)
        sub:addOption("Skill: Release (pray, rat field)" .. tail, z, onTestSkill, "release", playerObj)
        sub:addOption("Skill: Rat Spout (throws me 3 tiles)" .. tail, z, onTestSkill, "spout", playerObj)
        sub:addOption("Skill: Rat Swarm (dash toward me, field stays)" .. tail, z, onTestSkill, "swarm", playerObj)
        sub:addOption("Skill: Instant Swarm (dash toward me, 50 rats)" .. tail, z, onTestSkill, "snap", playerObj)
        sub:addOption("Skill: Vanish (teleport about 7 tiles from me)" .. tail, z, onTestSkill, "vanish", playerObj)
        sub:addOption("Skill: Recall (gather rats, back to idle)" .. tail, z, onTestSkill, "recall", playerObj)
        sub:addOption("Remove rat field, reset cooldowns" .. tail, z, onTestSkill, "clear", playerObj)
        sub:addOption("Kill: Nirvana (kneel, scatter 10 live + 290 dead plague rats)" .. tail, z, onTestSkill, "death", playerObj)
        sub:addOption("Clip only: Vanish in place" .. tail, z, onTestPlay, "vanish")
    else
        local o = sub:addOption("No cultist within " .. tostring(TEST_RANGE) .. " tiles", nil, nil)
        o.notAvailable = true
    end
end
Events.OnFillWorldObjectContextMenu.Add(onFillMenu)

return M
