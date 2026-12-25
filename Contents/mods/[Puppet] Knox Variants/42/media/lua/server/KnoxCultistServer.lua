-- KnoxCultistServer: 컬티스트 스킬 발동과 쥐 AI (MP 서버 + SP). 규칙·수치는 shared/KnoxCultist.lua 머리 주석.
--
-- 흐름:
--   scan      2초마다 좀비 목록에서 컬티스트를 찾아 기록(rec)을 만든다
--   think     0.3초마다 컬티스트별 판단: 표적 있음 + 쥐 없음 -> 릴리즈 / 표적 있음 + 쥐 있음 + 거리 조건 -> 랫스웜
--   릴리즈     Play{seq=release} 방송 -> 기도 반복이 시작되는 시각부터 C.RELEASE_DROPS 표대로 쥐를 소환
--   랫스웜     Play{seq=swarm} 방송 -> 쥐를 retrieve 로 돌려 불러들이고 지움 -> Swarm 클립의 손 짚는 시각부터 손끝에 다시 소환해 dash
--   thinkRat  쥐마다 0.4초 간격: wander / chase(자율 공격) / dash 끝 판정
-- 서버는 초당 10틱이라 쥐 소환·삭제 시각은 최대 0.1초 늦는다.
if isClient() then return end

require "KnoxClock"
require "KnoxVariantId"
require "KnoxCultist"
local C = KnoxCultist

local S = {}
KnoxCultistServer = S

local MP  = isServer()
local LOG = "[KnoxVariants][CultistServer] "
local function log(msg) print(LOG .. tostring(msg)) end

local _cult = {}    -- [IsoZombie] = rec
local _rat  = {}    -- [IsoAnimal] = r
local _dashOn, _dashOff = {}, {}   -- 이번 틱에 방송할 쥐 id (MP)
local _dying = {}   -- 컬티스트가 죽어 같이 죽인 쥐: { a, at }

local function now() return KnoxClock.now() end

-- 방송. SP 는 sendServerCommand 가 동작하지 않아 클라 처리 함수를 직접 부른다
local function send(cmd, args, player)
    if MP then
        if player then sendServerCommand(player, C.NET, cmd, args) else sendServerCommand(C.NET, cmd, args) end
    elseif C.onServerCommand then
        C.onServerCommand(cmd, args)
    end
end

local function dist2(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return dx * dx + dy * dy
end

local function playerList()
    if MP then return getOnlinePlayers() end
    return IsoPlayer.getPlayers()
end

local function validPlayer(p)
    return p ~= nil and not p:isDead() and not p:isInvisible() and not p:isZombiesDontAttack()
end

-- 동작을 시작할 수 없는 좀비 상태. 서버는 원격 좀비의 애니 상태를 getRealState 로만 안다
local BLOCK_STATES = {
    attack = true, climbfence = true, climbwindow = true, falldown = true, onground = true, getup = true,
    getdown = true, staggerback = true, hitreaction = true, falling = true, fakedead = true, bumped = true,
    thump = true, pathfind = false,
}
local function stateOf(z)
    local s
    if MP then s = z:getRealState() else s = z:getCurrentActionContextStateName() end
    s = string.lower(tostring(s or ""))
    s = string.gsub(s, "%-network$", "")
    return s
end
local function canAct(z)
    if z:isDead() or z:isKnockedDown() then return false end
    return not BLOCK_STATES[stateOf(z)]
end

-- ── 쥐 다루기 ───────────────────────────────────────────────────────────────
local function setDash(r, on)
    if r.dash == on then return end
    r.dash = on
    local a = r.a
    if on then a:setVariable(C.VAR_RAT_DASH, true) else a:clearVariable(C.VAR_RAT_DASH) end
    if MP then
        local id = a:getOnlineID()
        if on then _dashOn[#_dashOn + 1] = id else _dashOff[#_dashOff + 1] = id end
    end
end

local function prepMove(a, run)
    a:setIgnoreMovement(false)
    local b = a:getBehavior()
    if b then
        b:setBlockMovement(false)
        b:resetBehaviorAction()
    end
    a:clearVariable("idleAction")
    if run then a:setVariable("animalRunning", true) else a:clearVariable("animalRunning") end
end

local function goTo(r, x, y, z, run)
    local ok, err = pcall(function()
        prepMove(r.a, run)
        r.a:pathToLocation(math.floor(x), math.floor(y), math.floor(z))
    end)
    if not ok and not r.errLogged then
        r.errLogged = true
        log("ERROR rat path to location: " .. tostring(err))
    end
end

local function goChr(r, chr, run)
    local ok, err = pcall(function()
        prepMove(r.a, run)
        r.a:pathToCharacter(chr)
    end)
    if not ok and not r.errLogged then
        r.errLogged = true
        log("ERROR rat path to character: " .. tostring(err))
    end
end

local function forget(r)
    _rat[r.a] = nil
    r.gone = true
end

local function removeRat(r)
    forget(r)
    local ok, err = pcall(function() r.a:remove() end)
    if not ok then log("ERROR rat remove: " .. tostring(err)) end
end

--- 쥐 한 마리 소환. (wx, wy) 는 소수 좌표. 반환: r 또는 nil
local function spawnRat(rec, wx, wy, wz, t)
    local cell = getCell()
    local sq = cell and cell:getGridSquare(math.floor(wx), math.floor(wy), math.floor(wz))
    if not sq then return nil end
    local a = nil
    local ok, err = pcall(function()
        a = IsoAnimal.new(cell, sq:getX(), sq:getY(), sq:getZ(), C.RAT_TYPE, C.RAT_BREED)
        a:setWild(false)
        a:getModData()[C.RAT_MODKEY] = true
        a:setX(wx)
        a:setY(wy)
        a:addToWorld()
    end)
    if not ok or not a then
        if not rec.spawnErrLogged then
            rec.spawnErrLogged = true
            log("ERROR rat spawn: " .. tostring(err))
        end
        return nil
    end
    local r = { a = a, rec = rec, mode = "wander", born = t, thinkAt = t + ZombRand(100, 400), repath = 0, dash = false }
    _rat[a] = r
    rec.rats[#rec.rats + 1] = r
    return r
end

local function pruneRats(rec)
    local list = rec.rats
    for i = #list, 1, -1 do
        if list[i].gone then table.remove(list, i) end
    end
    return #list
end

-- ── 물기 ────────────────────────────────────────────────────────────────────
local BITE_PARTS = nil
local function biteParts()
    if not BITE_PARTS then
        BITE_PARTS = { BodyPartType.Foot_L, BodyPartType.Foot_R, BodyPartType.LowerLeg_L, BodyPartType.LowerLeg_R }
    end
    return BITE_PARTS
end

local function bite(r, p, t)
    r.biteAt = t + C.BITE_COOLDOWN_MS
    local parts = biteParts()
    local part = p:getBodyDamage():getBodyPart(parts[ZombRand(#parts) + 1])
    if not part then return end
    part:AddDamage(C.BITE_DAMAGE)
    local scratched = ZombRand(100) < C.BITE_SCRATCH_PCT
    if scratched then part:setScratched(true, true) end   -- 두 번째 true = 좀비 감염 없음
    if MP then syncBodyPart(part, 0xFFFFFFFFFFF) end
    send("Bitten", {}, MP and p or nil)
    local rec = r.rec
    rec.bites = (rec.bites or 0) + 1
    if rec.bites <= 3 or rec.bites % 20 == 0 then
        log("bite #" .. tostring(rec.bites) .. " player=" .. tostring(p:getUsername()) .. " scratched=" .. tostring(scratched)
            .. " zid=" .. tostring(rec.z:getOnlineID()))
    end
end

-- 쥐가 플레이어를 물기 시작하면 컬티스트에게 알린다 (좀비 표적은 소유 클라가 정한다)
local function alert(rec, p, t)
    if t < (rec.alertAt or 0) then return end
    rec.alertAt = t + 3000
    local tg = rec.z:getTarget()
    if tg and instanceof(tg, "IsoPlayer") and not tg:isDead() then return end
    send("Alert", { zid = rec.z:getOnlineID(), pid = p:getOnlineID(), zobj = (not MP) and rec.z or nil, pobj = (not MP) and p or nil })
    log("alert cultist zid=" .. tostring(rec.z:getOnlineID()) .. " player=" .. tostring(p:getUsername()))
end

-- ── 쥐 AI ───────────────────────────────────────────────────────────────────
local function nearestPlayer(r)
    local list = playerList()
    if not list then return nil, 0 end
    local a, z = r.a, r.rec.z
    local best, bd = nil, C.RAT_DETECT * C.RAT_DETECT
    local leash2 = C.RAT_LEASH * C.RAT_LEASH
    local az = math.floor(a:getZ())
    for i = 0, list:size() - 1 do
        local p = list:get(i)
        if validPlayer(p) and math.floor(p:getZ()) == az then
            local d = dist2(a:getX(), a:getY(), p:getX(), p:getY())
            if d <= bd and dist2(z:getX(), z:getY(), p:getX(), p:getY()) <= leash2 then
                best, bd = p, d
            end
        end
    end
    return best, math.sqrt(bd)
end

local function thinkRat(r, t)
    if r.mode == "retrieve" then return end   -- stepRetrieve 가 맡는다
    local a, rec = r.a, r.rec
    local p, d = nearestPlayer(r)
    if r.mode == "dash" then
        local done = t >= r.dashUntil or dist2(a:getX(), a:getY(), r.dx, r.dy) < 2.25 or (p ~= nil and d <= 1.2)
        if not done then
            if t >= r.repath then
                goTo(r, r.dx, r.dy, r.dz, true)
                r.repath = t + 700
            end
            return
        end
        setDash(r, false)
        r.mode = "wander"
        r.repath = 0
    end
    if p then
        if r.mode ~= "chase" then
            r.mode = "chase"
            r.repath = 0
        end
        if d <= C.BITE_RANGE and t >= (r.biteAt or 0) then bite(r, p, t) end
        if t >= r.repath then
            goChr(r, p, true)
            r.repath = t + 500
        end
        alert(rec, p, t)
        return
    end
    r.mode = "wander"
    local z = rec.z
    local far = C.RADIUS + 1
    if dist2(a:getX(), a:getY(), z:getX(), z:getY()) > far * far then
        if t >= r.repath then
            goChr(r, z, true)
            r.repath = t + 700
        end
        return
    end
    if t >= (r.wanderAt or 0) or (t >= (r.wanderMin or 0) and not a:isAnimalMoving()) then
        local ang = ZombRandFloat(0, 6.2832)
        local rad = ZombRandFloat(0.6, C.RADIUS)
        goTo(r, z:getX() + math.cos(ang) * rad, z:getY() + math.sin(ang) * rad, z:getZ(), false)
        r.wanderAt = t + ZombRand(2000, 5000)
        r.wanderMin = t + 800
    end
end

-- ── 컬티스트 기록 ───────────────────────────────────────────────────────────
local function newRec(z, t)
    local rec = { z = z, rats = {}, nextThink = t, busyUntil = 0, nextRelease = 0, nextSwarm = 0, lastTargetAt = t }
    _cult[z] = rec
    log("cultist tracked zid=" .. tostring(z:getOnlineID()) .. " at " .. tostring(math.floor(z:getX())) .. ","
        .. tostring(math.floor(z:getY())) .. "," .. tostring(math.floor(z:getZ())))
    return rec
end

--- 기록을 지운다. kill = true 면 쥐를 죽이고(시체가 남는다), 아니면 그냥 지운다
local function drop(rec, kill, why)
    _cult[rec.z] = nil
    local n = 0
    for i = 1, #rec.rats do
        local r = rec.rats[i]
        if not r.gone then
            n = n + 1
            if kill then
                forget(r)
                pcall(function() r.a:setHealth(0) end)
                _dying[#_dying + 1] = { a = r.a, at = now() + 1500 }
            else
                removeRat(r)
            end
        end
    end
    rec.rats = {}
    rec.spawn, rec.retr, rec.out = nil, nil, nil
    log("cultist dropped why=" .. tostring(why) .. " rats=" .. tostring(n) .. " killed=" .. tostring(kill))
end

local function facing(z)
    local a = math.rad(z:getDirectionAngle())
    return math.cos(a), math.sin(a)
end

-- ── 릴리즈 ──────────────────────────────────────────────────────────────────
local function startRelease(rec, t, why)
    local z = rec.z
    local fx, fy = facing(z)
    rec.spawn = { i = 1, base = t + C.CLIP_MS.PrayStart, x = z:getX(), y = z:getY(), z = z:getZ(), fx = fx, fy = fy, made = 0 }
    rec.busyUntil = t + C.CLIP_MS.PrayStart + C.CLIP_MS.PrayLoop + C.CLIP_MS.PrayEnd
    rec.nextRelease = t + C.RELEASE_COOLDOWN_MS
    rec.nextSwarm = math.max(rec.nextSwarm, rec.busyUntil + C.SWARM_AFTER_RELEASE_MS)
    send("Play", { zid = z:getOnlineID(), seq = "release", zobj = (not MP) and z or nil })
    log("release start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why) .. " state=" .. stateOf(z)
        .. " drops=" .. tostring(#C.RELEASE_DROPS))
end

local function stepReleaseSpawns(rec, t)
    local sp = rec.spawn
    local drops = C.RELEASE_DROPS
    while sp.i <= #drops and t >= sp.base + drops[sp.i][1] do
        local d = drops[sp.i]
        local ox, oy = C.offset(sp.fx, sp.fy, d[2], d[3])
        if spawnRat(rec, sp.x + ox, sp.y + oy, sp.z, t) then sp.made = sp.made + 1 end
        sp.i = sp.i + 1
    end
    if sp.i > #drops then
        rec.spawn = nil
        log("release spawned rats=" .. tostring(sp.made) .. "/" .. tostring(#drops) .. " zid=" .. tostring(rec.z:getOnlineID()))
    end
end

-- ── 랫스웜 ──────────────────────────────────────────────────────────────────
local function startSwarm(rec, target, t, why)
    local z = rec.z
    local dx, dy = target:getX() - z:getX(), target:getY() - z:getY()
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.01 then dx, dy, len = 0, 1, 1 end
    dx, dy = dx / len, dy / len
    local ids, objs = {}, {}
    local n = pruneRats(rec)
    for i = 1, n do
        local r = rec.rats[i]
        r.mode = "retrieve"
        r.leapAt = nil
        r.repath = 0
        setDash(r, true)
        if MP then ids[#ids + 1] = r.a:getOnlineID() else objs[#objs + 1] = r.a end
    end
    rec.retr = { deadline = t + C.CLIP_MS.Retrieve - 30, got = 0, total = n }
    rec.dir = { x = dx, y = dy, sx = z:getX(), sy = z:getY(), sz = z:getZ() }
    rec.busyUntil = t + C.CLIP_MS.Retrieve + C.CLIP_MS.Swarm
    rec.nextSwarm = rec.busyUntil + C.SWARM_COOLDOWN_MS
    send("Play", {
        zid = z:getOnlineID(), seq = "swarm", dx = dx, dy = dy, x = z:getX(), y = z:getY(), z = math.floor(z:getZ()),
        rats = ids, zobj = (not MP) and z or nil, ratObjs = (not MP) and objs or nil,
    })
    log("swarm start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why) .. " rats=" .. tostring(n)
        .. string.format(" dir=%.2f,%.2f dist=%.1f", dx, dy, len) .. " state=" .. stateOf(z))
end

local function stepRetrieve(rec, t)
    local re, z = rec.retr, rec.z
    local leap2 = C.LEAP_RANGE * C.LEAP_RANGE
    local late = t >= re.deadline
    for i = 1, #rec.rats do
        local r = rec.rats[i]
        if not r.gone and r.mode == "retrieve" then
            local a = r.a
            if not r.leapAt and dist2(a:getX(), a:getY(), z:getX(), z:getY()) <= leap2 then r.leapAt = t end
            if late or (r.leapAt and t - r.leapAt >= C.LEAP_MS) then
                if late and not r.leapAt then re.late = (re.late or 0) + 1 end
                removeRat(r)
                re.got = re.got + 1
            elseif t >= r.repath then
                goChr(r, z, true)
                r.repath = t + 300
            end
        end
    end
    if late then
        rec.retr = nil
        pruneRats(rec)
        local t0 = rec.busyUntil - C.CLIP_MS.Swarm
        rec.out = { i = 0, n = re.got, a = t0 + C.SWARM_OUT_A_MS, b = t0 + C.SWARM_OUT_B_MS, made = 0 }
        log("retrieve done zid=" .. tostring(z:getOnlineID()) .. " got=" .. tostring(re.got) .. "/" .. tostring(re.total)
            .. " tooFar=" .. tostring(re.late or 0))
    end
end

local function stepSwarmOut(rec, t)
    local o, d = rec.out, rec.dir
    if o.n <= 0 then
        rec.out = nil
        return
    end
    local hx, hy = C.offset(d.x, d.y, C.HAND_FWD, C.HAND_RIGHT)
    hx, hy = d.sx + hx, d.sy + hy
    while o.i < o.n do
        local due = o.a
        if o.n > 1 then due = o.a + (o.b - o.a) * o.i / (o.n - 1) end
        if t < due then break end
        local r = spawnRat(rec, hx, hy, d.sz, t)
        if r then
            local fan = math.rad(ZombRandFloat(-C.DASH_FAN_DEG, C.DASH_FAN_DEG))
            local cs, sn = math.cos(fan), math.sin(fan)
            local fx, fy = d.x * cs - d.y * sn, d.x * sn + d.y * cs
            r.mode = "dash"
            r.dx, r.dy, r.dz = hx + fx * C.DASH_TILES, hy + fy * C.DASH_TILES, d.sz
            r.dashUntil = t + C.DASH_MAX_MS
            r.repath = t + 700
            r.thinkAt = t + 300
            setDash(r, true)
            goTo(r, r.dx, r.dy, r.dz, true)
            o.made = o.made + 1
        end
        o.i = o.i + 1
    end
    if o.i >= o.n then
        rec.out = nil
        log("swarm out done zid=" .. tostring(rec.z:getOnlineID()) .. " rats=" .. tostring(o.made) .. "/" .. tostring(o.n))
    end
end

-- ── 컬티스트 판단 ───────────────────────────────────────────────────────────
local function think(rec, t)
    local z = rec.z
    local n = pruneRats(rec)
    local tg = z:getTarget()
    local has = tg ~= nil and instanceof(tg, "IsoPlayer") and not tg:isDead()
    if has then rec.lastTargetAt = t end
    if t < rec.busyUntil or rec.spawn or rec.retr or rec.out then return end
    if n == 0 then
        if has and t >= rec.nextRelease and canAct(z) then startRelease(rec, t, "alert") end
        return
    end
    if not has then
        if t - rec.lastTargetAt > C.CALM_MS then
            for i = 1, #rec.rats do
                if not rec.rats[i].gone then removeRat(rec.rats[i]) end
            end
            rec.rats = {}
            log("calm: rats recalled zid=" .. tostring(z:getOnlineID()) .. " rats=" .. tostring(n))
        end
        return
    end
    if n >= C.SWARM_MIN_RATS and t >= rec.nextSwarm and canAct(z) and math.floor(tg:getZ()) == math.floor(z:getZ()) then
        local d = math.sqrt(dist2(z:getX(), z:getY(), tg:getX(), tg:getY()))
        if d >= C.SWARM_MIN_DIST and d <= C.SWARM_MAX_DIST then startSwarm(rec, tg, t, "target") end
    end
end

local function stepCultist(rec, t)
    local z = rec.z
    if z:isDead() then
        drop(rec, true, "dead")
        return
    end
    if z:getCurrentSquare() == nil or not C.isCultist(z) then
        drop(rec, false, "unloaded")
        return
    end
    if rec.spawn then stepReleaseSpawns(rec, t) end
    if rec.retr then stepRetrieve(rec, t) end
    if rec.out then stepSwarmOut(rec, t) end
    if t >= rec.nextThink then
        rec.nextThink = t + 300
        think(rec, t)
    end
end

local function scan(t)
    local cell = getCell()
    local list = cell and cell:getZombieList()
    if not list then return end
    for i = 0, list:size() - 1 do
        local z = list:get(i)
        if z and not _cult[z] and not z:isDead() and C.isCultist(z) then newRec(z, t) end
    end
end

-- ── 틱 ──────────────────────────────────────────────────────────────────────
local _nextScan = 0

local function tick()
    local t = now()
    if t >= _nextScan then
        _nextScan = t + 2000
        scan(t)
    end
    local recs = nil
    for _, rec in pairs(_cult) do
        recs = recs or {}
        recs[#recs + 1] = rec
    end
    if recs then
        for i = 1, #recs do
            local ok, err = pcall(stepCultist, recs[i], t)
            if not ok then
                log("ERROR cultist step: " .. tostring(err))
                drop(recs[i], false, "error")
            end
        end
    end
    local due = nil
    for _, r in pairs(_rat) do
        if t >= r.thinkAt then
            due = due or {}
            due[#due + 1] = r
        end
    end
    if due then
        for i = 1, #due do
            local r = due[i]
            if not r.gone then
                r.thinkAt = t + 400
                local a = r.a
                if a:isDead() or (t - r.born > 1000 and a:getCurrentSquare() == nil) then
                    forget(r)
                else
                    local ok, err = pcall(thinkRat, r, t)
                    if not ok and not r.errLogged then
                        r.errLogged = true
                        log("ERROR rat think: " .. tostring(err))
                    end
                end
            end
        end
    end
    if MP and (#_dashOn > 0 or #_dashOff > 0) then
        send("RatDash", { on = _dashOn, off = _dashOff })
        _dashOn, _dashOff = {}, {}
    end
    if #_dying > 0 then
        for i = #_dying, 1, -1 do
            local e = _dying[i]
            if t >= e.at then
                table.remove(_dying, i)
                if not e.a:isDead() then pcall(function() e.a:remove() end) end
            end
        end
    end
end
Events.OnTick.Add(tick)

Events.OnZombieDead.Add(function(z)
    local rec = _cult[z]
    if rec then drop(rec, true, "dead event") end
end)

-- ── 시험 ────────────────────────────────────────────────────────────────────
--- 시험 메뉴용. what = "release" | "swarm" | "clear". 조건(표적·쿨다운)을 무시하고 바로 건다
function S.test(z, what, player)
    if not z or z:isDead() or not C.isCultist(z) then
        log("test rejected: not a cultist")
        return
    end
    local t = now()
    local rec = _cult[z] or newRec(z, t)
    local n = pruneRats(rec)
    local who = player and player:getUsername() or "?"
    if what == "clear" then
        for i = 1, #rec.rats do
            if not rec.rats[i].gone then removeRat(rec.rats[i]) end
        end
        rec.rats = {}
        rec.spawn, rec.retr, rec.out = nil, nil, nil
        rec.nextRelease, rec.nextSwarm = 0, 0   -- 재생 중인 동작(busyUntil)은 그대로 둔다
        log("test clear by=" .. who .. " rats=" .. tostring(n))
        return
    end
    if rec.spawn or rec.retr or rec.out or t < rec.busyUntil then
        log("test rejected: busy what=" .. tostring(what) .. " by=" .. who)
        return
    end
    rec.lastTargetAt = t
    if what == "release" then
        startRelease(rec, t, "test by " .. who)
    elseif what == "swarm" then
        if n == 0 then
            log("test rejected: no rats (run release first) by=" .. who)
            return
        end
        if not player then
            log("test rejected: no player for direction")
            return
        end
        startSwarm(rec, player, t, "test by " .. who)
    end
end

if MP then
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
    Events.OnClientCommand.Add(function(module, command, player, args)
        if module ~= C.NET or command ~= "Test" then return end
        local role = player and player:getRole()
        if not role or not role:hasCapability(Capability.UseDebugContextMenu) then
            log("test ignored: no permission from=" .. tostring(player and player:getUsername()))
            return
        end
        local zid = tonumber(args and args["zid"])
        local z = zid and findZombie(zid)
        if not z then
            log("test ignored: zombie not found zid=" .. tostring(zid))
            return
        end
        S.test(z, tostring(args["what"]), player)
    end)
end
