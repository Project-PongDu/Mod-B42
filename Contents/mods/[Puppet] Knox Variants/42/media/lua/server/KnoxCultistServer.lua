-- KnoxCultistServer: 컬티스트 스킬 발동과 랫스웜 피해 (MP 서버 + SP). 규칙·수치는 shared/KnoxCultist.lua 머리 주석.
--
-- 흐름:
--   scan   2초마다 좀비 목록에서 컬티스트를 찾아 기록(rec)을 만든다
--   think  0.3초마다 컬티스트별 판단:
--            경계 + 장판 없음        -> 릴리즈
--            장판 있음 + 표적 거리    -> 배니시(가깝거나 멀 때) / 랫스웜
--            경계 풀림 + 장판 있음    -> 리콜
--   클라에 보내는 명령: Play { zid, seq, dx, dy, x2, y2, z2, dx2, dy2 } / VanishDest / Field(장판 유지 알림) / FieldOff / Bitten
-- 쥐는 클라 화면 연출이라 서버에는 없다. 돌진 피해는 셰이더와 같은 시간·속도 식으로 파도가 있는 구간을 계산해 준다.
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

local FIELD_BEAT_MS = 4000   -- 장판이 켜져 있다고 다시 알리는 간격 (나중에 다가온 클라용)
local LOST_MS       = 3000   -- 칸을 이만큼 못 얻으면 언로드로 본다 (순간이동 직후 잠깐 칸이 비는 것은 봐준다)
local BUSY_PAD_MS   = 250    -- 클라의 동작이 통신 지연만큼 늦게 끝나므로 다음 스킬까지 두는 여유
local IMMUNE_PAD_MS = 700    -- 같은 이유로 서버 무적을 더 유지하는 시간
local HEARD_MS      = 3500   -- 소유 클라가 알린 "소리에 끌림" 이 유효한 시간

local _cult = {}    -- [IsoZombie] = rec

local function now() return KnoxClock.now() end

-- 방송. SP 는 sendServerCommand 가 동작하지 않아 클라 처리 함수를 직접 부른다
local function send(cmd, args, player)
    if MP then
        if player then sendServerCommand(player, C.NET, cmd, args) else sendServerCommand(C.NET, cmd, args) end
    elseif C.onServerCommand then
        C.onServerCommand(cmd, args)
    end
end

-- 좀비를 가리키는 인자. SP 는 onlineID 가 전부 -1 이라 객체를 같이 넘긴다
local function argsFor(z)
    local a = { zid = z:getOnlineID() }
    if not MP then a.zobj = z end
    return a
end

local function dist(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return math.sqrt(dx * dx + dy * dy)
end

local function playerList()
    if MP then return getOnlinePlayers() end
    return IsoPlayer.getPlayers()
end

-- 동작을 시작할 수 없는 좀비 상태. 서버는 원격 좀비의 애니 상태를 getRealState 로만 안다
local BLOCK_STATES = {
    attack = true, climbfence = true, climbwindow = true, falldown = true, onground = true, getup = true,
    getdown = true, staggerback = true, hitreaction = true, falling = true, fakedead = true, bumped = true,
    thump = true,
}
local function stateOf(z)
    local s
    if MP then s = z:getRealState() else s = z:getCurrentActionContextStateName() end
    s = string.lower(tostring(s or ""))
    s = string.gsub(s, "%-network$", "")
    return s
end
local function canAct(z)
    if z:isDead() or z:isKnockedDown() or z:isOnFloor() then return false end
    return not BLOCK_STATES[stateOf(z)]
end

-- (ax, ay) 에서 (bx, by) 를 보는 단위 방향
local function dirTo(ax, ay, bx, by)
    local d = dist(ax, ay, bx, by)
    if d < 0.01 then return 0, 1 end
    return (bx - ax) / d, (by - ay) / d
end

local function sameFloor(a, b)
    return math.floor(a:getZ()) == math.floor(b:getZ())
end

local function targetOf(z)
    local tg = z:getTarget()
    if tg ~= nil and instanceof(tg, "IsoPlayer") and C.validPlayer(tg) then return tg end
    return nil
end

-- ── 컬티스트 기록 ───────────────────────────────────────────────────────────
local function newRec(z, t)
    local rec = { z = z, field = false, nextThink = t, busyUntil = 0, nextRelease = 0, nextSwarm = 0, nextVanish = 0,
        heardUntil = 0, immuneUntil = 0, seenAt = t }
    _cult[z] = rec
    log("cultist tracked zid=" .. tostring(z:getOnlineID()) .. " at " .. tostring(math.floor(z:getX())) .. ","
        .. tostring(math.floor(z:getY())) .. "," .. tostring(math.floor(z:getZ())))
    return rec
end

local function drop(rec, why)
    _cult[rec.z] = nil
    if rec.immune then
        rec.immune = false
        C.endImmune(rec.z)
    end
    log("cultist dropped why=" .. tostring(why) .. " field=" .. tostring(rec.field))
end

-- ── 스킬 ────────────────────────────────────────────────────────────────────
local function startRelease(rec, t, why)
    local z = rec.z
    rec.field = true
    rec.busyUntil = t + C.seqMs("release") + BUSY_PAD_MS
    rec.nextSwarm = math.max(rec.nextSwarm, rec.busyUntil + C.SWARM_AFTER_RELEASE_MS)
    rec.beatAt = rec.busyUntil + FIELD_BEAT_MS
    local a = argsFor(z)
    a.seq = "release"
    send("Play", a)
    log("release start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why) .. " state=" .. stateOf(z))
end

local function startRecall(rec, t, why)
    local z = rec.z
    rec.field = false
    rec.busyUntil = t + C.seqMs("recall") + BUSY_PAD_MS
    local a = argsFor(z)
    a.seq = "recall"
    send("Play", a)
    log("recall start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why))
end

local function startSwarm(rec, target, t, why)
    local z = rec.z
    local dx, dy = dirTo(z:getX(), z:getY(), target:getX(), target:getY())
    rec.field = false
    rec.busyUntil = t + C.seqMs("swarm") + BUSY_PAD_MS
    rec.nextSwarm = rec.busyUntil + C.SWARM_COOLDOWN_MS
    rec.nextRelease = rec.busyUntil + C.RELEASE_AFTER_SWARM_MS
    rec.dash = { t0 = t, x = z:getX(), y = z:getY(), z = math.floor(z:getZ()), dx = dx, dy = dy, nextHit = {}, hits = 0 }
    local a = argsFor(z)
    a.seq, a.dx, a.dy = "swarm", dx, dy
    send("Play", a)
    log("swarm start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why)
        .. string.format(" dir=%.2f,%.2f dist=%.1f", dx, dy, dist(z:getX(), z:getY(), target:getX(), target:getY()))
        .. " state=" .. stateOf(z))
end

-- ── 랫스웜 피해 ─────────────────────────────────────────────────────────────
-- 손끝을 떠난 지 s 초 된 쥐가 컬티스트에게서 떨어진 거리 (칸). 셰이더의 돌진 식 x 1.5
local function dashReach(s)
    if s <= 0 then return 0 end
    local d
    if s < 0.35 then d = 2.25 * s + 2.55 * s * s / 0.7 else d = 1.23375 + 4.8 * (s - 0.35) end
    return (0.24 + d) * 1.5
end

local BITE_PARTS = nil
local function biteParts()
    if not BITE_PARTS then
        BITE_PARTS = { BodyPartType.Foot_L, BodyPartType.Foot_R, BodyPartType.LowerLeg_L, BodyPartType.LowerLeg_R }
    end
    return BITE_PARTS
end

local function dashHit(rec, p)
    local parts = biteParts()
    local part = p:getBodyDamage():getBodyPart(parts[ZombRand(#parts) + 1])
    if not part then return end
    part:AddDamage(C.DASH_DAMAGE)
    local scratched = ZombRand(100) < C.DASH_SCRATCH_PCT
    if scratched then part:setScratched(true, true) end   -- 두 번째 true = 좀비 감염 없음
    if MP then syncBodyPart(part, 0xFFFFFFFFFFF) end
    send("Bitten", {}, MP and p or nil)
    rec.dash.hits = rec.dash.hits + 1
    log("swarm hit player=" .. tostring(p:getUsername()) .. " scratched=" .. tostring(scratched)
        .. " zid=" .. tostring(rec.z:getOnlineID()))
end

local function stepDash(rec, t)
    local d = rec.dash
    local s = (t - d.t0) / 1000
    if s < C.DASH_OUT_A_S then return end
    if s > C.DASH_END_S then
        rec.dash = nil
        log("swarm done zid=" .. tostring(rec.z:getOnlineID()) .. " hits=" .. tostring(d.hits))
        return
    end
    local front = math.min(dashReach(s - C.DASH_OUT_A_S), C.DASH_TILES) + 0.4
    local rear  = dashReach(s - C.DASH_OUT_B_S) - 0.4
    local spread = math.tan(math.rad(C.DASH_FAN_DEG))
    local list = playerList()
    if not list then return end
    for i = 0, list:size() - 1 do
        local p = list:get(i)
        if C.validPlayer(p) and math.floor(p:getZ()) == d.z and p:getVehicle() == nil then
            local px, py = p:getX() - d.x, p:getY() - d.y
            local along = px * d.dx + py * d.dy
            local side = math.abs(px * d.dy - py * d.dx)
            if along > 0 and along >= rear and along <= front and side <= C.DASH_HALF_W + spread * along then
                local k = p:getOnlineID()
                if t >= (d.nextHit[k] or 0) and C.lineOpen(d.x, d.y, d.z, p:getX(), p:getY(), p:getZ()) then
                    d.nextHit[k] = t + C.DASH_HIT_MS
                    dashHit(rec, p)
                end
            end
        end
    end
end

-- ── 배니시 ──────────────────────────────────────────────────────────────────
local STEPS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

--- 도착 자리를 고른다. 컬티스트 자리에서 걸어서 갈 수 있는 칸만 훑는다(벽·닫힌 문·창문을 넘지 않는다).
--- 표적까지 C.VANISH_GOAL 칸에 가깝고 표적이 보이는 칸을 우선한다. 반환: x, y, z(칸 가운데) 또는 nil, 훑은 칸 수
local function pickDest(rec, tx, ty)
    local z = rec.z
    local ox, oy, oz = math.floor(rec.ox or z:getX()), math.floor(rec.oy or z:getY()), math.floor(z:getZ())
    local cell = getCell()
    local start = cell:getGridSquare(ox, oy, oz)
    if not start then return nil, 0 end
    local R = C.VANISH_RANGE
    local seen = { [0] = true }
    local queue = { { start, 0, 0 } }
    local head, cand = 1, {}
    while head <= #queue do
        local q = queue[head]
        head = head + 1
        local sq, qx, qy = q[1], q[2], q[3]
        local moved = math.sqrt(qx * qx + qy * qy)
        if moved >= C.VANISH_MIN_MOVE then
            local d = dist(ox + qx + 0.5, oy + qy + 0.5, tx, ty)
            if d >= C.VANISH_GOAL_MIN and d <= C.VANISH_GOAL_MAX then
                cand[#cand + 1] = { x = ox + qx, y = oy + qy, s = math.abs(d - C.VANISH_GOAL) + ZombRandFloat(0, 1.5) }
            end
        end
        for i = 1, 4 do
            local nx, ny = qx + STEPS[i][1], qy + STEPS[i][2]
            local key = nx * 1000 + ny
            if not seen[key] and nx * nx + ny * ny <= R * R then
                local to = cell:getGridSquare(ox + nx, oy + ny, oz)
                if to and to:isFree(false) and not to:isVehicleIntersecting()
                    and not sq:isBlockedTo(to) and not sq:isWindowTo(to) then
                    seen[key] = true
                    queue[#queue + 1] = { to, nx, ny }
                end
            end
        end
    end
    if #cand == 0 then return nil, #queue end
    table.sort(cand, function(a, b) return a.s < b.s end)
    local best = cand[1]
    for i = 1, math.min(#cand, 12) do
        if C.lineOpen(cand[i].x, cand[i].y, oz, tx, ty, oz) then
            best = cand[i]
            break
        end
    end
    return { x = best.x + 0.5, y = best.y + 0.5, z = oz }, #queue
end

local function putDest(a, dest, tx, ty)
    a.x2, a.y2, a.z2 = dest.x, dest.y, dest.z
    a.dx2, a.dy2 = dirTo(dest.x, dest.y, tx, ty)
end

local function startVanish(rec, target, t, why)
    local z = rec.z
    rec.ox, rec.oy = z:getX(), z:getY()
    local tx, ty = target:getX(), target:getY()
    local d = dist(rec.ox, rec.oy, tx, ty)
    local dest, searched = pickDest(rec, tx, ty)
    if not dest then
        rec.nextVanish = t + C.VANISH_RETRY_MS
        log("vanish skipped: no place zid=" .. tostring(z:getOnlineID()) .. " searched=" .. tostring(searched)
            .. string.format(" dist=%.1f", d))
        return false
    end
    rec.busyUntil = t + C.seqMs("vanish") + BUSY_PAD_MS
    rec.immuneUntil = t + C.seqMs("vanish") + IMMUNE_PAD_MS
    rec.nextVanish = rec.busyUntil + C.VANISH_COOLDOWN_MS
    rec.nextSwarm = math.max(rec.nextSwarm, rec.busyUntil + 1000)
    rec.beatAt = rec.busyUntil + FIELD_BEAT_MS
    rec.aim = { at = t + C.VANISH_AIM_MS, target = target, x = dest.x, y = dest.y }
    local a = argsFor(z)
    a.seq = "vanish"
    a.dx, a.dy = dirTo(rec.ox, rec.oy, tx, ty)
    putDest(a, dest, tx, ty)
    send("Play", a)
    log("vanish start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why)
        .. string.format(" dist=%.1f from=%.1f,%.1f to=%.1f,%.1f", d, rec.ox, rec.oy, dest.x, dest.y)
        .. " searched=" .. tostring(searched) .. " state=" .. stateOf(z))
    return true
end

-- 잠기기 직전: 그동안 표적이 움직였으면 도착 자리를 다시 고른다
local function stepAim(rec, t)
    local aim = rec.aim
    if t < aim.at then return end
    rec.aim = nil
    local p, z = aim.target, rec.z
    if not C.validPlayer(p) or not sameFloor(p, z) then return end
    local tx, ty = p:getX(), p:getY()
    local d = dist(aim.x, aim.y, tx, ty)
    if d >= C.VANISH_GOAL_MIN and d <= C.VANISH_GOAL_MAX then return end
    local dest = pickDest(rec, tx, ty)
    if not dest then
        log("vanish keeps place zid=" .. tostring(z:getOnlineID()) .. string.format(" dist=%.1f", d))
        return
    end
    local a = argsFor(z)
    putDest(a, dest, tx, ty)
    send("VanishDest", a)
    log("vanish re-aimed zid=" .. tostring(z:getOnlineID()) .. string.format(" dist=%.1f to=%.1f,%.1f", d, dest.x, dest.y))
end

-- ── 판단 ────────────────────────────────────────────────────────────────────
local function think(rec, t)
    local z = rec.z
    if t < rec.busyUntil then return end
    local tg = targetOf(z)
    local alert = tg ~= nil or t < rec.heardUntil
    if not alert then
        if not rec.field then return end
        rec.calmAt = rec.calmAt or t
        if t - rec.calmAt >= C.CALM_MS and canAct(z) then
            rec.calmAt = nil
            startRecall(rec, t, "calm")
        end
        return
    end
    rec.calmAt = nil
    if not canAct(z) then return end
    if not rec.field then
        if t >= rec.nextRelease then startRelease(rec, t, tg and "target" or "sound") end
        return
    end
    if not tg or not sameFloor(tg, z) then return end
    local d = dist(z:getX(), z:getY(), tg:getX(), tg:getY())
    if t >= rec.nextVanish and (d < C.VANISH_NEAR or d > C.VANISH_FAR) then
        if startVanish(rec, tg, t, d < C.VANISH_NEAR and "near" or "far") then return end
    end
    if t >= rec.nextSwarm and d >= C.SWARM_MIN_DIST and d <= C.SWARM_MAX_DIST
        and C.lineOpen(z:getX(), z:getY(), z:getZ(), tg:getX(), tg:getY(), tg:getZ()) then
        startSwarm(rec, tg, t, "target")
    end
end

local function stepCultist(rec, t)
    local z = rec.z
    if z:isDead() then
        drop(rec, "dead")
        return
    end
    if z:getCurrentSquare() ~= nil then rec.seenAt = t end
    if t - rec.seenAt > LOST_MS then
        drop(rec, "unloaded")
        return
    end
    if not C.isCultist(z) then
        drop(rec, "not a cultist")
        return
    end
    if t < rec.immuneUntil then
        rec.immune = true
        C.keepImmune(z)
    elseif rec.immune then
        rec.immune = false
        C.endImmune(z)
        log("vanish done zid=" .. tostring(z:getOnlineID()) .. string.format(" at=%.1f,%.1f", z:getX(), z:getY()))
    end
    if rec.aim then stepAim(rec, t) end
    if rec.dash then stepDash(rec, t) end
    if t >= rec.nextThink then
        rec.nextThink = t + 300
        think(rec, t)
    end
    if rec.field and t >= (rec.beatAt or 0) and t >= rec.busyUntil then
        rec.beatAt = t + FIELD_BEAT_MS
        send("Field", argsFor(z))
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
    if not recs then return end
    for i = 1, #recs do
        local ok, err = pcall(stepCultist, recs[i], t)
        if not ok then
            log("ERROR cultist step: " .. tostring(err))
            drop(recs[i], "error")
        end
    end
end
Events.OnTick.Add(tick)

Events.OnZombieDead.Add(function(z)
    local rec = _cult[z]
    if rec then drop(rec, "dead event") end
end)

-- 한 틱에 여러 번 맞아도 무적이 풀리지 않게, 맞는 순간 다시 세운다 (피해 계산보다 먼저 불린다)
Events.OnWeaponHitCharacter.Add(function(_attacker, target, _weapon, _damage)
    local rec = _cult[target]
    if rec and rec.immune then target:setAvoidDamage(true) end
end)

--- 소유 클라가 알림: 이 컬티스트가 소리에 끌려 움직이고 있다
function S.heard(z)
    local rec = z and _cult[z]
    if rec then rec.heardUntil = now() + HEARD_MS end
end

-- ── 시험 ────────────────────────────────────────────────────────────────────
--- 시험 메뉴용. what = "release" | "swarm" | "vanish" | "recall" | "clear". 조건(표적·쿨다운)을 무시하고 바로 건다
function S.test(z, what, player)
    if not z or z:isDead() or not C.isCultist(z) then
        log("test rejected: not a cultist")
        return
    end
    local t = now()
    local rec = _cult[z] or newRec(z, t)
    local why = "test by " .. (player and player:getUsername() or "?")
    if what == "clear" then
        rec.field, rec.dash, rec.calmAt = false, nil, nil
        rec.nextRelease, rec.nextSwarm, rec.nextVanish = 0, 0, 0   -- 재생 중인 동작(busyUntil)은 그대로 둔다
        send("FieldOff", argsFor(z))
        log("clear, " .. why)
        return
    end
    if t < rec.busyUntil then
        log("test rejected: busy what=" .. tostring(what) .. ", " .. why)
        return
    end
    if what == "release" then
        startRelease(rec, t, why)
    elseif not rec.field then
        log("test rejected: no rat field (run release first), " .. why)
    elseif what == "recall" then
        startRecall(rec, t, why)
    elseif not player then
        log("test rejected: no player")
    elseif what == "swarm" then
        startSwarm(rec, player, t, why)
    elseif what == "vanish" then
        startVanish(rec, player, t, why)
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
        if module ~= C.NET then return end
        local zid = tonumber(args and args["zid"])
        if command == "Heard" then
            for z, rec in pairs(_cult) do
                if z:getOnlineID() == zid then
                    rec.heardUntil = now() + HEARD_MS
                    break
                end
            end
        elseif command == "Test" then
            local role = player and player:getRole()
            if not role or not role:hasCapability(Capability.UseDebugContextMenu) then
                log("test ignored: no permission from=" .. tostring(player and player:getUsername()))
                return
            end
            local z = zid and findZombie(zid)
            if not z then
                log("test ignored: zombie not found zid=" .. tostring(zid))
                return
            end
            S.test(z, tostring(args["what"]), player)
        end
    end)
end
