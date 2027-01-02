-- KnoxCultistServer: 컬티스트 스킬 발동과 명중 판정 (MP 서버 + SP). 규칙·수치는 shared/KnoxCultist.lua 머리 주석.
--
-- 흐름:
--   scan   2초마다 좀비 목록에서 컬티스트를 찾아 기록(rec)을 만든다
--   think  0.3초마다 컬티스트별 판단:
--            경계 + 장판 없음        -> 릴리즈. 장판은 경계가 풀릴 때까지 켜 둔다
--            3칸 안에 사람            -> 랫 스파우트 (쿨타임 없음)
--            멀거나 다른 층           -> 배니시 / 3~10칸 -> 랫스웜, 쿨타임이면 즉발 스웜 (장판은 그대로)
--            2칸 안으로 다가온 사람    -> 배니시 (스파우트보다 먼저, 쿨타임이면 스파우트)
--            밀치기·근접 무기에 맞음  -> 배니시 (쿨타임이 아니면. 하던 스킬도 끊는다)
--            경계 풀림 + 장판 있음    -> 리콜
--            두드리는 중(thump)        -> 그 면에 랫 스파우트 (표적·장판이 없어도. 두드리는 동작은 나오지 않는다)
--   step   체력이 C.HP_BUFFER 이하        -> 너바나 (startDeath / stepDeath, 쥐는 KnoxPlagueRatServer.lua)
--   소유 클라가 동작을 시작하지 못하면 Rejected 로 알려 오고, 서버는 그 스킬을 되돌린다 (S.rejected)
--   클라에 보내는 명령: Play { zid, seq, dx, dy, x2, y2, z2, dx2, dy2 } / VanishDest / Field(장판 유지 알림) / FieldOff
--                        Spout { zid, x, y, z, dx, dy }(쥐기둥이 솟는 자리) / Throw { pid, kind, side, dx, dy, along, lim }(맞은 플레이어를 날린다)
--                        Cancel { zid, seq }(그 스킬은 없던 일이다. seq = "death" 면 나가 있는 파도도 더는 때리지 않는다)
--                        DeadPlay { zid }(한 방에 죽었다: 죽어 가는 몸에 너바나 동작을 튼다. 서 있다가 죽었을 때만)
--   클라가 보내는 것: Hit { zid, kind, x, y, dx, dy, along, side }(맞았다) / Aim { zid, x, y, dx, dy }(쥐가 나가는 순간의 자리와 방향) / Rejected /
--                        VanishDest { zid, x2, y2, z2, dx2, dy2 }(잠기는 순간에 정한 도착 자리) /
--                        Aggro { zid, pid }(쫓는 표적, 소리면 pid -1) / Started { zid, seq, pid }(소유 클라가 먼저 시작한 동작)
-- 쥐는 클라 화면 연출이라 서버에는 없다. 명중은 맞는 사람의 클라가 판정하고(cultist_ratfield.lua) 서버는 확인만 한다 (S.hit).
-- 오브젝트 피해는 셰이더와 같은 시간·속도 식으로 파도가 있는 구간을 서버가 계산한다.
-- 맞은 사람은 맞은 순간부터 그 스킬이 끝날 때까지 같은 간격으로 C.BITES_* 번 물린다 (startBites / stepBites / biteOnce).
if isClient() then return end

require "KnoxClock"
require "KnoxVariantId"
require "KnoxCultist"
require "KnoxSlammer"
require "KnoxCultistThrow"
require "KnoxPlagueRat"
local C = KnoxCultist
local THROW = KnoxCultistThrow

local S = {}
KnoxCultistServer = S

local MP  = isServer()
local LOG = "[KnoxVariants][CultistServer] "
local function log(msg) print(LOG .. tostring(msg)) end

local FIELD_BEAT_MS = 4000   -- 장판이 켜져 있다고 다시 알리는 간격 (나중에 다가온 클라용)
local HIT_GRACE_MS  = 800    -- 스파우트가 때리는 시각을 지나 이만큼까지 클라의 명중 알림을 받는다
local HIT_DRIFT     = 8      -- 알려 온 자리가 서버가 아는 자리와 이만큼 넘게 다르면 무시한다 (칸)
local LOST_MS       = 3000   -- 칸을 이만큼 못 얻으면 언로드로 본다 (순간이동 직후 잠깐 칸이 비는 것은 봐준다)
local BUSY_PAD_MS   = C.BUSY_PAD_MS
local DEATH_RETRY_MS   = 400   -- 소유 클라가 너바나 동작을 못 틀었을 때(아직 누워 있음) 다시 보내는 간격
local DEAD_CORPSE_PAD_MS = 1500 -- 즉사 뒤 클라가 죽는 동작을 끝내고 시체를 만들 때까지 두는 여유 (통신 지연 + 클라 틱)
local DEATH_CONFIRM_MS = 700   -- 동작을 보낸 뒤 이만큼 거절이 없으면 쥐를 예약한다. C.DEATH_BURST_MS - 소환 준비 시간보다 짧아야 한다
local IMMUNE_PAD_MS = 700    -- 같은 이유로 서버 무적을 더 유지하는 시간
local AGGRO_MS      = 1500   -- 소유 클라가 알린 표적·소리가 유효한 시간 (0.5초마다 온다)
local OWN_GRACE_MS  = 600    -- 소유 클라가 먼저 시작한 동작을 받아 줄 때 봐주는 시간차

local _cult = {}    -- [IsoZombie] = rec
local _thrown = {}  -- [플레이어 온라인 ID] = { fly = 날아가는 동작이 끝나는 시각 (스파우트는 이때부터 다시 맞는다), up = 다 일어나는 시각 (랫스웜·즉발 스웜) }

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

-- 이미 방송한 스킬이 취소됐다. 안 알리면 다른 클라에는 파도가 남아, 그 클라의 플레이어만 피해 없이 혼자 날아간다
local function sendCancel(z, seq)
    local a = argsFor(z)
    a.seq = seq
    send("Cancel", a)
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
-- attack(물기)·thump(문 두드리기)는 막지 않는다: 붙으면 바로 배니시, 문 앞에서는 랫스웜
local BLOCK_STATES = {
    climbfence = true, climbwindow = true, falldown = true, onground = true, getup = true,
    getdown = true, staggerback = true, hitreaction = true, falling = true, fakedead = true, bumped = true,
    ["getup-fromonback"] = true, ["getup-fromonfront"] = true, ["staggerback-knockeddown"] = true,
}
local function stateOf(z)
    local s
    if MP then s = z:getRealState() else s = z:getCurrentActionContextStateName() end
    s = string.lower(tostring(s or ""))
    s = string.gsub(s, "%-network$", "")
    return s
end
-- 쓰러져 있는지. MP 서버의 원격 좀비는 isOnFloor 가 패킷으로 갱신되지 않는다 (NetworkZombieVariables.setBooleanVariables 는
-- 부활한 플레이어 좀비일 때만 반영). 강령술로 살아난 좀비는 IsoDeadBody.reanimate 가 서버 사본에 setOnFloor(true) 를 박아
-- 클라에서 일어나 걸어도 서버에선 계속 누운 것으로 남는다 -> 서버가 거는 스킬(랫스웜·배니시·리콜)이 한 번도 안 나갔다.
-- 그래서 MP 는 소유 클라가 올린 상태 이름(getRealState)만 본다: 누운 상태는 BLOCK_STATES·FLOOR_STATES 에 있다
local function isDown(z)
    if MP and stateOf(z) ~= "" then return false end
    return z:isKnockedDown() or z:isOnFloor()
end
local function canAct(z)
    if z:isDead() or isDown(z) then return false end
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

local function targetOf(rec, t)
    local tg = rec.z:getTarget()
    if tg ~= nil and instanceof(tg, "IsoPlayer") and C.validPlayer(tg) then return tg end
    -- 엔진은 강제로 찾은 표적을 바로 버린다. 소유 클라가 기억하는 표적을 쓴다
    if rec.aggro and t < rec.aggroUntil and C.validPlayer(rec.aggro) then return rec.aggro end
    return nil
end

-- ── 컬티스트 기록 ───────────────────────────────────────────────────────────
local function newRec(z, t)
    local rec = { z = z, field = false, nextThink = t, busyUntil = 0, nextSwarm = 0, nextSnap = 0, nextVanish = 0, beganAt = 0,
        heardUntil = 0, aggroUntil = 0, immuneUntil = 0, seenAt = t }
    _cult[z] = rec
    log("cultist tracked zid=" .. tostring(z:getOnlineID()) .. " at " .. tostring(math.floor(z:getX())) .. ","
        .. tostring(math.floor(z:getY())) .. "," .. tostring(math.floor(z:getZ())))
    return rec
end

local endBites   -- 아래 '쥐에게 물리기' 에서 정의

local function drop(rec, why)
    _cult[rec.z] = nil
    if rec.bites then
        for i = 1, #rec.bites do endBites(rec.bites[i], why) end
        rec.bites = nil
    end
    if rec.immune or rec.dying then
        rec.immune = false
        C.endImmune(rec.z)
    end
    log("cultist dropped why=" .. tostring(why) .. " field=" .. tostring(rec.field))
end

-- 장판 유지 알림. 배니시가 남은 쿨타임(vl)을 같이 보낸다: 맞는 순간 클라가 비틀거림 대신 배니시를 틀지 정한다
local function sendField(rec, t)
    local a = argsFor(rec.z)
    a.vl = math.max(0, rec.nextVanish - t)
    send("Field", a)
end

-- ── 스킬 ────────────────────────────────────────────────────────────────────
local function startRelease(rec, t, why)
    local z = rec.z
    rec.seq, rec.beganAt = "release", t
    rec.field = true
    rec.busyUntil = t + C.seqMs("release") + BUSY_PAD_MS
    rec.nextSwarm = math.max(rec.nextSwarm, rec.busyUntil + C.SWARM_AFTER_RELEASE_MS)
    rec.nextSnap = math.max(rec.nextSnap, rec.busyUntil + C.SWARM_AFTER_RELEASE_MS)
    rec.beatAt = rec.busyUntil + FIELD_BEAT_MS
    local a = argsFor(z)
    a.seq = "release"
    send("Play", a)
    log("release start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why) .. " state=" .. stateOf(z))
end

local function startRecall(rec, t, why)
    local z = rec.z
    rec.seq, rec.beganAt = "recall", t
    rec.field = false
    rec.busyUntil = t + C.seqMs("recall") + BUSY_PAD_MS
    local a = argsFor(z)
    a.seq = "recall"
    send("Play", a)
    log("recall start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why))
end

--- 장판은 그대로 둔다. snap = 즉발 스웜
local function startSwarm(rec, target, t, why, snap)
    local z = rec.z
    local seq = snap and "swarmOnly" or "swarm"
    local dx, dy = dirTo(z:getX(), z:getY(), target:getX(), target:getY())
    rec.seq, rec.beganAt = seq, t
    rec.busyUntil = t + C.seqMs(seq) + BUSY_PAD_MS
    local t0 = t
    if snap then
        t0 = t - C.SNAP_SKIP_S * 1000   -- 회수를 건너뛴 만큼 앞당겨, 아래 돌진 판정을 랫스웜과 같은 식으로 쓴다
        rec.nextSnap = rec.busyUntil + C.SNAP_COOLDOWN_MS
    else
        rec.nextSwarm = rec.busyUntil + C.SWARM_COOLDOWN_MS
        rec.nextSnap = math.max(rec.nextSnap, t + C.DASH_END_S * 1000 + 500)   -- 앞 파도가 다 사라진 뒤에
    end
    rec.dash = { t0 = t0, kind = snap and "snap" or "swarm", bites = snap and C.BITES_SNAP or C.BITES_SWARM, x = z:getX(), y = z:getY(), z = math.floor(z:getZ()), dx = dx, dy = dy, hits = 0,
        gnawed = {}, nextGnaw = 0, broke = 0 }
    local a = argsFor(z)
    a.seq, a.dx, a.dy, a.pid = seq, dx, dy, target:getOnlineID()   -- 방향은 소유 클라가 pid 를 따라보다가 다시 정한다 (S.aim)
    if not MP then a.pobj = target end
    send("Play", a)
    log((snap and "instant swarm" or "swarm") .. " start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why)
        .. string.format(" dir=%.2f,%.2f dist=%.1f", dx, dy, dist(z:getX(), z:getY(), target:getX(), target:getY()))
        .. " state=" .. stateOf(z))
end

-- ── 맞은 플레이어 ───────────────────────────────────────────────────────────
local function isThrown(p, t)
    local e = _thrown[p:getOnlineID()]
    return e ~= nil and t < e.up
end

local function isFlying(p, t)
    local e = _thrown[p:getOnlineID()]
    return e ~= nil and t < e.fly
end

--- 스킬에 맞을 수 있는 플레이어인지 (같은 층, 차 밖). 앉아 있든 넘어져 있든 자세는 따지지 않는다.
--- spout = 랫 스파우트: 날아가는 동작만 끝나면 누워 있거나 일어나는 중에도 다시 맞는다 (12-27 사용자). 랫스웜·즉발 스웜은 다 일어난 뒤에
local function hittable(p, h, t, spout)
    if not (C.validPlayer(p) and math.floor(p:getZ()) == h and p:getVehicle() == nil) then return false end
    if spout then return not isFlying(p, t) end
    return not isThrown(p, t)
end

-- ── 쥐에게 물리기 ───────────────────────────────────────────────────────────
-- 한 번 무는 판정은 KE WildLifes 감염된 쥐의 공격과 같다: 바닐라 BodyDamage.DamageFromAnimal (베임·깊은 상처 없는 동물) + 좀비 감염 없음.
-- 그 함수는 IsoAnimal 을 받아야 해서 같은 순서로 옮겨 적었다. 맞은 반응(HitReaction)은 날아가는 동작을 끊으므로 뺐다.

--- 쥐 한 마리의 힘. 바닐라 strength 유전자 (AnimalGene.initAllele + doMutation): 보통 0.2~0.6
local function ratStrength()
    local v = ZombRandFloat(0.2, 0.6)
    if ZombRand(100) < 15 then v = ZombRandFloat(0, 1) end
    if ZombRand(100) <= 10 then v = v + (ZombRand(2) == 0 and 0.05 or -0.05) end
    if ZombRand(100) <= 5 then v = v + 0.2 end
    return math.max(v, 0.05)
end

--- 한 번 문다. b.dmg 가 있으면 그 피해(역병생쥐), 없으면 무작위 힘의 쥐 한 마리
local function biteOnce(b)
    local p = b.p
    local bd = p:getBodyDamage()
    local i = ZombRand(BodyPartType.ToIndex(BodyPartType.MAX))
    local part, blood = bd:getBodyPart(BodyPartType.FromIndex(i)), BloodBodyPartType.FromIndex(i)
    if ZombRand(100) < p:getBodyPartClothingDefense(i, true, false) then
        b.blocked = b.blocked + 1
        p:addHoleFromZombieAttacks(blood, false)
        return
    end
    p:addHole(blood)
    for _ = 1, 3 do p:splatBloodFloorBig() end
    if ZombRand(2) == 0 then
        b.scratches = b.scratches + 1
        part:setScratched(true, true)   -- 둘째 true = 좀비 감염 없음
    end
    local dmg = b.dmg or C.BITE_DAMAGE * ratStrength()
    local ty = part:getType()
    if ty == BodyPartType.Head or ty == BodyPartType.Neck then
        dmg = dmg * 4
    elseif ty == BodyPartType.Torso_Upper then
        dmg = dmg * 2
    end
    part:AddDamage(dmg)
    b.health = b.health + dmg * BodyPartType.getDamageModifyer(i)
    p:getStats():add(CharacterStat.PAIN, bd:getInitialScratchPain() * BodyPartType.getPainModifyer(i))
    if MP then
        syncBodyPart(part, 0xFFFFFFFFFFF)
        syncPlayerStats(p, SyncPlayerStatsPacket.getBitMaskForStat(CharacterStat.PAIN))
    end
end

S.biteOnce = biteOnce   -- KnoxPlagueRatServer.lua 도 쓴다

--- 물리기가 끝났다. 옷 구멍은 여기서 한 번만 다른 클라에 알린다
endBites = function(b, why)
    if MP and b.n > 0 then b.p:syncVisuals() end
    log("bites end kind=" .. b.kind .. " player=" .. tostring(b.p:getUsername()) .. " why=" .. tostring(why)
        .. " bites=" .. b.n .. "/" .. b.count .. " blocked=" .. b.blocked .. " scratches=" .. b.scratches
        .. string.format(" healthLoss=%.2f", b.health))
end

--- 지금부터 endAt(스킬이 끝나는 시각)까지 같은 간격으로 count 번: 첫 번은 맞은 순간, 마지막은 endAt
local function startBites(rec, p, kind, t, endAt, count)
    if (p:isGodMod() or KnoxProtect.safe(p)) then
        log("bites skipped: god mode player=" .. tostring(p:getUsername()))
        return
    end
    rec.bites = rec.bites or {}
    local gap = math.max(endAt - t, 0) / (count - 1)
    rec.bites[#rec.bites + 1] = { p = p, kind = kind, t0 = t, gap = gap, count = count, n = 0, blocked = 0, scratches = 0, health = 0 }
    log("bites start kind=" .. kind .. " player=" .. tostring(p:getUsername()) .. " zid=" .. tostring(rec.z:getOnlineID())
        .. string.format(" count=%d gapMs=%.0f", count, gap))
end

local function stepBites(rec, t)
    local keep = {}
    for k = 1, #rec.bites do
        local b = rec.bites[k]
        local why = nil
        while not why and t >= b.t0 + b.gap * b.n do
            if b.p:isDead() then
                why = "player dead"
            elseif not b.p:isExistInTheWorld() then
                why = "player gone"
            else
                b.n = b.n + 1
                biteOnce(b)
                if b.n >= b.count then why = "done" end
            end
        end
        if why then endBites(b, why) else keep[#keep + 1] = b end
    end
    rec.bites = #keep > 0 and keep or nil
end

--- 플레이어를 날린다. (dx, dy) = 날아가는 방향, along = 컬티스트까지 거리(랫스웜), front = 엎드려 떨어지는지,
--- endAt = 이 스킬이 끝나는 시각 (그때까지 bites 번 물린다), (x, y) = 맞은 사람이 알려 온 자기 자리
local function throwPlayer(rec, p, kind, front, dx, dy, along, t, endAt, bites, x, y, own)
    local side = front and "Front" or "Back"
    local full = THROW.reach(kind, along)
    local lim, block = THROW.limit(x, y, p:getZ(), dx, dy, full)
    if own then lim = math.max(math.min(own, full), 0) end   -- 맞은 사람이 이미 이 거리로 날아가고 있다
    local pl = THROW.plan(kind, side, along, lim)
    _thrown[p:getOnlineID()] = { fly = t + (pl.total + THROW.REHIT_S) * 1000, up = t + (pl.total + THROW.GETUP_S) * 1000 }
    local a = { pid = p:getOnlineID(), kind = kind, side = side, dx = dx, dy = dy, along = along, lim = lim }
    if not MP then a.pobj = p end
    send("Throw", a)
    startBites(rec, p, kind, t, endAt, bites)
    log("throw kind=" .. kind .. " side=" .. side .. " player=" .. tostring(p:getUsername())
        .. string.format(" along=%.1f dist=%.2f/%.2f secs=%.2f", along, lim, full, pl.total) .. " blockedBy=" .. tostring(block))
end

-- ── 랫 스파우트 ─────────────────────────────────────────────────────────────
--- 스파우트를 쓸 상대: 표적이 먼저, 아니면 3칸 안의 아무 플레이어 (옆에서 때리는 사람을 놓치지 않게)
local function spoutTarget(rec, tg, t)
    local z = rec.z
    local h = math.floor(z:getZ())
    local function ok(p)
        return hittable(p, h, t, true) and dist(z:getX(), z:getY(), p:getX(), p:getY()) < C.SPOUT_RANGE
            and C.lineOpen(z:getX(), z:getY(), h, p:getX(), p:getY(), h)
    end
    if tg and ok(tg) then return tg end
    local list = playerList()
    if not list then return nil end
    for i = 0, list:size() - 1 do
        local p = list:get(i)
        if ok(p) then return p end
    end
    return nil
end

-- 뭔가를 두드리는 중(thump)일 때 쓰는 스파우트 (12-27 사용자: 두드리는 대상이 무엇이든 스파우트로 부순다).
-- 사람 대신 보는 쪽 바로 앞에 쥐기둥을 세우고, 솟는 순간 슬래머 돌진과 같은 함수로 그 면을 부순다 (건물 벽은 제외)
-- (ox, oy) = 소유 클라가 알려 온 보는 방향 (S.started). 없으면 서버가 아는 방향
local function startWallSpout(rec, t, ox, oy)
    local z = rec.z
    local fwd = z:getForwardDirection()
    local dx, dy
    if ox and oy then dx, dy = dirTo(0, 0, ox, oy) else dx, dy = dirTo(0, 0, fwd:getX(), fwd:getY()) end
    rec.busyUntil = t + C.seqMs("strike") + BUSY_PAD_MS
    rec.seq, rec.beganAt = "strike", t
    rec.spout = { t0 = t, wall = true, dx = dx, dy = dy }
    local a = argsFor(z)
    a.seq = "strike"
    a.dx, a.dy = dx, dy
    send("Play", a)
    local tt = z:getThumpTarget()
    log("wall spout start zid=" .. tostring(z:getOnlineID()) .. string.format(" dir=%.2f,%.2f", dx, dy)
        .. " thumpTarget=" .. tostring(tt and tt:getObjectName()) .. " field=" .. tostring(rec.field)
        .. " by=" .. ((ox and oy) and "owner" or "server"))
end

local function stepWallSpout(rec, e, t)
    local z = rec.z
    if not e.x and t >= e.t0 + C.SPOUT_AIM_MS then
        e.x, e.y, e.z = z:getX() + e.dx * 0.7, z:getY() + e.dy * 0.7, math.floor(z:getZ())
        local a = argsFor(z)
        a.x, a.y, a.z, a.dx, a.dy = e.x, e.y, e.z, e.dx, e.dy
        send("Spout", a)
    end
    if e.x and not e.broke and t >= e.t0 + C.SPOUT_HIT_MS then
        e.broke = true
        -- 보는 쪽에 가까운 면부터. 부서진 면이 나오면 거기서 끝낸다
        local faces = {}
        local ax, ay = math.abs(e.dx), math.abs(e.dy)
        local fx, fy = e.dx > 0 and "E" or "W", e.dy > 0 and "S" or "N"
        if ax >= ay then
            faces[1] = fx
            if ay > 0.35 then faces[2] = fy end
        else
            faces[1] = fy
            if ax > 0.35 then faces[2] = fx end
        end
        local SL = KnoxSlammer   -- breakObstacles is published on the shared table by server/KnoxSlammerServer.lua
        local n, used = 0, "-"
        if SL and SL.breakObstacles then
            for i = 1, #faces do
                local ok, res = pcall(SL.breakObstacles, z, math.floor(z:getX()), math.floor(z:getY()), faces[i])
                if not ok then
                    log("ERROR wall spout break: " .. tostring(res))
                elseif res and res > 0 then
                    n, used = res, faces[i]
                    break
                end
            end
        end
        log("wall spout hit zid=" .. tostring(z:getOnlineID()) .. " faces=" .. table.concat(faces, ",") .. " broke=" .. n .. " face=" .. used)
    end
    if e.x and t >= e.t0 + C.SPOUT_HIT_MS + HIT_GRACE_MS then rec.spout = nil end
end

local function startSpout(rec, p, t, why)
    local z = rec.z
    rec.busyUntil = t + C.seqMs("strike") + BUSY_PAD_MS
    rec.seq, rec.beganAt = "strike", t
    rec.spout = { t0 = t, target = p }
    local a = argsFor(z)
    a.seq = "strike"
    a.dx, a.dy = dirTo(z:getX(), z:getY(), p:getX(), p:getY())
    send("Play", a)
    log("spout start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why) .. " player=" .. tostring(p:getUsername())
        .. string.format(" dist=%.1f", dist(z:getX(), z:getY(), p:getX(), p:getY())) .. " field=" .. tostring(rec.field) .. " state=" .. stateOf(z))
end

-- 쥐기둥이 솟기 전이면 없던 일로 한다. 클라의 시계가 늦으므로 조금 늦은 것까지 받는다. 반환: 취소했으면 true
local function cancelSpout(rec, t, why)
    local e = rec.spout
    if not e or e.struck or t >= e.t0 + C.SPOUT_HIT_MS + BUSY_PAD_MS then return false end
    rec.spout = nil
    send("SpoutCancel", argsFor(rec.z))
    log("spout cancelled zid=" .. tostring(rec.z:getOnlineID()) .. " why=" .. why .. string.format(" at=%dms", t - e.t0))
    return true
end

local function stepSpout(rec, t)
    local e = rec.spout
    local z = rec.z
    if e.wall then
        stepWallSpout(rec, e, t)
        return
    end
    if not e.x and t >= e.t0 + C.SPOUT_AIM_MS then
        local p = e.target
        local h = math.floor(z:getZ())
        if not C.validPlayer(p) or math.floor(p:getZ()) ~= h then
            rec.spout = nil
            log("spout cancelled: target gone zid=" .. tostring(z:getOnlineID()))
            return
        end
        e.dx, e.dy = dirTo(z:getX(), z:getY(), p:getX(), p:getY())
        local d = math.min(dist(z:getX(), z:getY(), p:getX(), p:getY()), C.SPOUT_AIM_MAX)
        e.x, e.y, e.z = z:getX() + e.dx * d, z:getY() + e.dy * d, h
        local a = argsFor(z)
        a.x, a.y, a.z, a.dx, a.dy = e.x, e.y, h, e.dx, e.dy
        send("Spout", a)
    end
    if e.x and t >= e.t0 + C.SPOUT_HIT_MS + HIT_GRACE_MS then
        rec.spout = nil
        log("spout done zid=" .. tostring(z:getOnlineID()) .. string.format(" at=%.1f,%.1f", e.x, e.y) .. " hits=" .. (e.hits or 0))
    end
end

-- ── 랫스웜 오브젝트 피해 ────────────────────────────────────────────────────
-- 파도가 덮은 칸의 네 면을 슬래머 돌진과 같은 함수로 부순다 (12-27 사용자: 슬래머가 돌진으로 부수는 것은 랫스웜으로도 부서진다).
-- KnoxSlammerServer.breakObstacles: 문·창문·바리케이드·건축물·휘는 울타리·부서지는 담장, 그리고 길을 막는 가구·담장은 강제 제거.
-- 건물 벽은 안 부순다. 그래서 건물 안팎을 가르는 면은 문·창문·건축물이 있을 때만 건드린다 (벽 너머 가구까지 지우지 않게).
local WAVE_FACES = { N = { 0, -1 }, S = { 0, 1 }, E = { 1, 0 }, W = { -1, 0 } }
local function breakSquare(rec, d, sq, x, y)
    local SL = KnoxSlammer   -- breakObstacles is published on the shared table by server/KnoxSlammerServer.lua
    if not SL or not SL.breakObstacles then return 0 end
    local cell = getCell()
    local n = 0
    for name, o in pairs(WAVE_FACES) do
        local op = cell:getGridSquare(x + o[1], y + o[2], d.z)
        if op then
            local through = sq:getBuilding() == op:getBuilding()
                or sq:getDoorTo(op) ~= nil or sq:getWindowTo(op) ~= nil
                or sq:getWindowThumpableTo(op) ~= nil or sq:getHoppableThumpableTo(op) ~= nil
            if through then
                local ok, res = pcall(SL.breakObstacles, rec.z, x, y, name, true)
                if not ok then
                    log("ERROR swarm break: " .. tostring(res))
                elseif res and res > 0 then
                    n = n + res
                end
            end
        end
    end
    return n
end

-- 파도가 지금 덮고 있는 칸(앞 front ~ 뒤 rear) 중 쥐가 닿는 칸을 부순다. 닿는 칸 = C.swarmOpen (막는 것이 없는 길로 이어진 칸).
-- 담장·울타리·창문이 부서지면 그 뒤 칸은 다음 차례(C.DASH_GNAW_MS 뒤)에 닿는다. 건물 벽 뒤는 끝까지 안 닿는다
local function gnawBand(rec, d, front, rear, spread)
    local cell = getCell()
    local seen, memo = {}, {}
    local a = math.max(rear, 0)
    while a <= front do
        local w = C.DASH_HALF_W + spread * a
        local s = -w
        while s <= w do
            local x = math.floor(d.x + d.dx * a - d.dy * s)
            local y = math.floor(d.y + d.dy * a + d.dx * s)
            local key = x * 100000 + y
            if not seen[key] and not d.gnawed[key] then
                seen[key] = true
                local sq = cell:getGridSquare(x, y, d.z)
                if sq and C.swarmOpen(d.x, d.y, d.z, x, y, d.z, memo) then
                    d.gnawed[key] = true
                    local n = breakSquare(rec, d, sq, x, y)
                    if n > 0 then
                        d.broke = d.broke + n
                        log("swarm broke n=" .. n .. " at " .. x .. "," .. y .. "," .. d.z .. " zid=" .. tostring(rec.z:getOnlineID()))
                    end
                end
            end
            s = s + 0.5
        end
        a = a + 0.5
    end
end

local function stepDash(rec, t)
    local d = rec.dash
    local s = (t - d.t0) / 1000
    local snap = d.kind == "snap"
    local tiles, outB, endS = C.dashOf(snap)   -- 즉발 스웜은 더 짧고 빠르다
    if s < C.DASH_OUT_A_S then return end
    if s > endS then
        rec.dash = nil
        log(d.kind .. " done zid=" .. tostring(rec.z:getOnlineID()) .. " hits=" .. tostring(d.hits) .. " broke=" .. tostring(d.broke))
        return
    end
    local front = math.min(C.dashReach(s - C.DASH_OUT_A_S, snap), tiles) + 0.4
    local rear  = C.dashReach(s - outB, snap) - 0.4
    local spread = math.tan(math.rad(C.DASH_FAN_DEG))
    if not d.aimed and s < C.DASH_OUT_A_S + 0.4 then return end   -- 방향 알림을 잠깐 기다린다
    if t >= d.nextGnaw then
        d.nextGnaw = t + C.DASH_GNAW_MS
        gnawBand(rec, d, front, rear, spread)
    end
end

--- 맞은 사람의 클라가 알림 (SP 는 직접 부른다). 그 스킬이 아직 진행 중이고 스킬 한 번에 처음 맞은 것이면 날린다
function S.hit(p, a)
    local zid, rec = tonumber(a.zid), a.zobj and _cult[a.zobj]
    if not rec then
        for z, r in pairs(_cult) do
            if z:getOnlineID() == zid then rec = r end
        end
    end
    local kind, x, y = tostring(a.kind), tonumber(a.x), tonumber(a.y)
    local dx, dy, along = tonumber(a.dx), tonumber(a.dy), tonumber(a.along)
    local t = now()
    local e = rec and ((kind == "spout" and rec.spout) or ((kind == "swept" or kind == "snap") and rec.dash)) or nil
    if e and kind ~= "spout" then kind = e.kind == "snap" and "snap" or "swept" end   -- 어느 파도인지는 서버 기록을 따른다
    local why = nil
    if not e or not e.dx then why = "skill not running"
    elseif not (x and y and dx and dy and along) then why = "bad args"
    elseif e.struck and e.struck[p] then why = "already hit"
    elseif not hittable(p, e.z, t, kind == "spout") then why = "not hittable"
    elseif dist(x, y, p:getX(), p:getY()) > HIT_DRIFT then why = "too far from server position"
    end
    if why then
        log("hit ignored: " .. why .. " kind=" .. kind .. " player=" .. tostring(p:getUsername()) .. " zid=" .. tostring(zid))
        return
    end
    e.struck = e.struck or {}
    e.struck[p] = true
    e.hits = (e.hits or 0) + 1
    log("hit kind=" .. kind .. " player=" .. tostring(p:getUsername()) .. string.format(" at=%.1f,%.1f serverLag=%.2f", x, y, dist(x, y, p:getX(), p:getY())))
    local front = a.side == "Front"
    if kind == "spout" then
        throwPlayer(rec, p, kind, front, dx, dy, 0, t, e.t0 + C.seqMs("strike"), C.BITES_SPOUT, x, y, tonumber(a.lim))
    else
        local _, _, endS = C.dashOf(kind == "snap")
        throwPlayer(rec, p, kind, front, dx, dy, along, t, e.t0 + endS * 1000, e.bites, x, y, tonumber(a.lim))
    end
end

--- 소유 클라가 알림: 쥐가 나가는 순간의 실제 자리와 방향. 문·건축물 피해도 이 값으로 계산하고, 다른 클라에도 전한다
function S.aim(z, x, y, dx, dy)
    local rec = z and _cult[z]
    local d = rec and rec.dash
    if not d or d.aimed or not (x and y and dx and dy) then return end
    local off = dist(d.x, d.y, x, y)
    if off > HIT_DRIFT then
        log(string.format("swarm aim ignored: too far off=%.1f zid=", off) .. tostring(z:getOnlineID()))
        return
    end
    log(string.format("swarm aimed dir=%.2f,%.2f turned=%.0f originOff=%.2f zid=", dx, dy,
        math.deg(math.acos(math.max(-1, math.min(1, dx * d.dx + dy * d.dy)))), off) .. tostring(z:getOnlineID()))
    d.aimed = true
    d.x, d.y, d.dx, d.dy = x, y, dx, dy
    local a = argsFor(z)
    a.x, a.y, a.dx, a.dy = x, y, dx, dy
    send("WaveAim", a)
end

-- ── 배니시 ──────────────────────────────────────────────────────────────────
local function putDest(a, dest, tx, ty)
    a.x2, a.y2, a.z2 = dest.x, dest.y, dest.z
    a.dx2, a.dy2 = dirTo(dest.x, dest.y, tx, ty)
end

-- 배니시가 하던 스킬을 끊는다: 아직 쥐가 안 나간 파도와 안 솟은 쥐기둥은 없던 일로 하고 쿨타임도 돌려준다
local function cancelSkill(rec, t)
    local d = rec.dash
    if d and (t - d.t0) / 1000 < C.DASH_OUT_A_S then
        rec.dash = nil
        if d.kind == "snap" then rec.nextSnap = rec.busyUntil + 1000 else rec.nextSwarm = rec.busyUntil + 1000 end
        log(d.kind .. " cancelled by vanish zid=" .. tostring(rec.z:getOnlineID()))
    end
    cancelSpout(rec, t, "vanish")
end

--- force = 맞았거나 너무 붙어서 쓰는 배니시: 클라가 비틀거림과 하던 동작(물기를 대신한 스파우트 등)을 끊고 시작한다
local function startVanish(rec, target, t, why, force)
    local z = rec.z
    rec.ox, rec.oy = z:getX(), z:getY()
    local tx, ty = target:getX(), target:getY()
    local d = dist(rec.ox, rec.oy, tx, ty)
    local dest, searched = C.pickDest(rec.ox, rec.oy, z:getZ(), tx, ty, target:getZ(), tx, ty)
    if not dest then
        rec.nextVanish = t + C.VANISH_RETRY_MS
        log("vanish skipped: no place zid=" .. tostring(z:getOnlineID()) .. " searched=" .. tostring(searched)
            .. string.format(" dist=%.1f", d))
        return false
    end
    rec.seq, rec.beganAt = "vanish", t
    rec.field, rec.calmAt = true, nil   -- 라이즈가 끝나면 장판이 깔려 있다
    rec.busyUntil = t + C.seqMs("vanish") + BUSY_PAD_MS
    rec.immuneUntil = t + C.seqMs("vanish") + IMMUNE_PAD_MS
    rec.nextVanish = rec.busyUntil + C.VANISH_COOLDOWN_MS
    rec.nextSwarm = math.max(rec.nextSwarm, rec.busyUntil + 1000)
    rec.nextSnap = math.max(rec.nextSnap, rec.busyUntil + 1000)
    rec.beatAt = rec.busyUntil + FIELD_BEAT_MS
    local a = argsFor(z)
    a.seq, a.pid = "vanish", target:getOnlineID()   -- 도착 자리는 소유 클라가 pid 를 보고 다시 정한다 (S.vanishDest)
    if not MP then a.pobj = target end
    rec.forced, rec.struckWas = force == true, nil
    if force then
        a.force = 1
        cancelSkill(rec, t)
    end
    a.dx, a.dy = dirTo(rec.ox, rec.oy, tx, ty)
    putDest(a, dest, tx, ty)
    send("Play", a)
    log("vanish start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why)
        .. string.format(" dist=%.1f from=%.1f,%.1f to=%.1f,%.1f,%d", d, rec.ox, rec.oy, dest.x, dest.y, dest.z)
        .. " searched=" .. tostring(searched) .. " state=" .. stateOf(z))
    return true
end

--- 밀치기나 근접 무기에 맞았다. 쿨타임이면 아무 일도 없다
local function noteStruck(rec, p, t)
    if rec.immune or rec.dying or t < rec.immuneUntil or t < rec.nextVanish or not C.validPlayer(p) then return end
    if rec.struck then return end
    rec.struck = { p = p, untilMs = t + C.STRUCK_KEEP_MS }
    log("struck zid=" .. tostring(rec.z:getOnlineID()) .. " by=" .. tostring(p:getUsername()) .. " seq=" .. tostring(t < rec.busyUntil and rec.seq or "-")
        .. " state=" .. stateOf(rec.z))
end

-- 보통은 소유 클라가 맞는 순간 먼저 시작한다(S.started). 여기는 넘어져 있었거나 담장을 넘는 중에 맞아 기다려야 할 때와 그게 안 됐을 때다
local function stepStruck(rec, t)
    local e, z = rec.struck, rec.z
    if t > e.untilMs or not C.validPlayer(e.p) then
        rec.struck = nil
        log("struck forgotten zid=" .. tostring(z:getOnlineID()) .. " state=" .. stateOf(z))
        return
    end
    if t < rec.nextVanish then return end
    if not C.STAGGER_STATES[stateOf(z)] and not canAct(z) then return end
    if isDown(z) then return end
    rec.struck = nil
    if not startVanish(rec, e.p, t, "struck", true) then return end
    rec.struckWas = e
end

--- 소유 클라가 알림: 잠기는 순간에 마지막으로 정한 도착 자리. 서버가 아는 상대 위치는 뒤처져 있어 소유 클라가 정한다. 다른 클라에도 전한다
function S.vanishDest(z, x, y, h, dx, dy)
    local rec = z and _cult[z]
    if not rec or rec.seq ~= "vanish" or not (x and y and h and dx and dy) then return end
    if dist(rec.ox, rec.oy, x, y) > C.VANISH_RANGE + 2 then
        log(string.format("vanish destination ignored: too far %.1f zid=", dist(rec.ox, rec.oy, x, y)) .. tostring(z:getOnlineID()))
        return
    end
    log(string.format("vanish re-aimed to=%.1f,%.1f,%d zid=", x, y, h) .. tostring(z:getOnlineID()))
    local a = argsFor(z)
    a.x2, a.y2, a.z2, a.dx2, a.dy2 = x, y, h, dx, dy
    send("VanishDest", a)
end

-- ── 너바나 ───────────────────────────────────────────────────────────
local FLOOR_STATES = { falldown = true, onground = true, getup = true, getdown = true, fakedead = true,
    ["getup-fromonback"] = true, ["getup-fromonfront"] = true, ["staggerback-knockeddown"] = true }
local WAIT_STATES = { climbfence = true, climbwindow = true, falling = true }
-- 즉사했을 때 이 상태였으면 쓰러지는 단계 없이 바로 시체가 된다 (너바나 동작을 틀 수 없다)
local DEAD_FLOOR_STATES = { onground = true, fakedead = true, getdown = true }

local function nirvanaAt(z, at, why, hold)
    return KnoxPlagueRatServer.nirvana(z:getX(), z:getY(), z:getZ(), at, why .. " zid=" .. tostring(z:getOnlineID()), hold)
end

--- 넘어진 채로 죽는다: 동작 없이 바로 쥐가 튀어나오고 그 자리에서 끝난다
local function dieOnFloor(rec, t, why)
    local d = rec.dying
    d.floor = true
    local at = t + KnoxPlagueRat.SPAWN_LEAD_MS
    if d.burst then d.burst.at = math.min(d.burst.at, at) else d.burst = nirvanaAt(rec.z, at, "on floor") end
    d.endAt = t + KnoxPlagueRat.SPAWN_LEAD_MS + 200
    log("death on floor zid=" .. tostring(rec.z:getOnlineID()) .. " why=" .. why .. " state=" .. stateOf(rec.z))
end

local function startDeath(rec, t, why)
    local z = rec.z
    rec.dying = { since = t }
    rec.dash, rec.spout, rec.field = nil, nil, false
    sendCancel(z, "death")
    if rec.bites then
        for i = 1, #rec.bites do endBites(rec.bites[i], "cultist dying") end
        rec.bites = nil
    end
    log("death start zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why) .. string.format(" hp=%.2f", z:getHealth())
        .. " state=" .. stateOf(z))
end

local function stepDeath(rec, t)
    local d, z = rec.dying, rec.z
    if not d.endAt then
        local s = stateOf(z)
        local waited = t - d.since
        if FLOOR_STATES[s] or isDown(z) then
            -- 넘어져 있다: 맞지 않게만 하고 바닐라가 일으켜 세우길 기다린다 (12-30 사용자). 끝내 못 일어나면 누운 채로 터진다
            C.holdImmune(z)
            if waited >= C.DEATH_GETUP_MS then
                dieOnFloor(rec, t, "still down")
            elseif not d.waitLogged then
                d.waitLogged = true
                log("death waits for getup zid=" .. tostring(z:getOnlineID()) .. " state=" .. s)
            end
            return
        end
        C.keepImmune(z)
        if d.retryAt and t < d.retryAt then return end
        if not (WAIT_STATES[s] and waited < C.DEATH_WAIT_MS) then
            d.endAt = t + C.seqMs("death") + BUSY_PAD_MS
            d.playAt = t
            log("death play sent zid=" .. tostring(z:getOnlineID()) .. " waited=" .. tostring(waited) .. "ms state=" .. s
                .. " tries=" .. tostring(d.tries or 0))
            local a = argsFor(z)
            a.seq = "death"
            send("Play", a)   -- SP 는 이 안에서 S.rejected 가 바로 불릴 수 있다. 이 뒤에 d 를 건드리지 말 것
        end
        return
    end
    C.keepImmune(z)
    -- 쥐 예약은 소유 클라의 거절이 없는 걸 본 뒤에 한다. 예약한 쥐는 취소할 수 없다
    if not d.burst and d.playAt and t >= d.playAt + DEATH_CONFIRM_MS then
        d.burst = nirvanaAt(z, d.playAt + C.DEATH_BURST_MS, "death")
    end
    if t < d.endAt then return end
    -- 끝: 여기서 실제로 죽인다. 엎드린 시체 자세가 클립 끝 자세와 같다
    d.killed = true
    C.endImmune(z)
    if not d.floor then z:setFallOnFront(true) end
    z:setOnFloor(true)
    if not z:isOnKillDone() then z:Kill(z:getAttackedBy()) end
    z:die()
    log("death done zid=" .. tostring(z:getOnlineID()) .. " floor=" .. tostring(d.floor == true) .. " killer=" .. tostring(z:getAttackedBy()))
end

-- ── 판단 ────────────────────────────────────────────────────────────────────
--- C.VANISH_NEAR 칸 안으로 다가온 가장 가까운 플레이어 (벽·닫힌 문 너머와 차 안은 빼고)
local function closePlayer(z)
    local list = playerList()
    if not list then return nil end
    local best, bestD = nil, C.VANISH_NEAR
    for i = 0, list:size() - 1 do
        local p = list:get(i)
        if C.validPlayer(p) and sameFloor(p, z) and p:getVehicle() == nil then
            local d = dist(z:getX(), z:getY(), p:getX(), p:getY())
            if d <= bestD and C.lineOpen(z:getX(), z:getY(), z:getZ(), p:getX(), p:getY(), p:getZ()) then best, bestD = p, d end
        end
    end
    return best
end

local function think(rec, t)
    local z = rec.z
    if t < rec.busyUntil then return end
    local tg = targetOf(rec, t)
    local alert = tg ~= nil or t < rec.heardUntil
    if not alert then
        -- 표적도 소리도 없이 두드리는 중 (예: 좀비가 공격하지 않음 상태의 플레이어 앞 담장): 두드리는 동작 대신 스파우트.
        -- 보통은 소유 클라가 먼저 시작해 알려 온다 (S.started). 여기는 그게 안 됐을 때를 위한 것
        if stateOf(z) == "thump" and canAct(z) then
            startWallSpout(rec, t)
            return
        end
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
    -- 장판이 언제나 먼저다. 보통은 소유 클라가 먼저 시작해 알려 오고(S.started), 여기는 그게 안 됐을 때를 위한 것
    if not rec.field then
        startRelease(rec, t, tg and "target" or "sound")
        return
    end
    if t >= rec.nextVanish then
        local c = closePlayer(z)
        if c and startVanish(rec, c, t, "near", true) then return end
    end
    local p = spoutTarget(rec, tg, t)
    if p then
        startSpout(rec, p, t, p == tg and "target" or "bystander")
        return
    end
    -- 뭔가를 두드리는 중: 그 자리에서 스파우트로 막는 것을 부순다 (표적 없이 소리를 쫓다 막혀도 쓴다)
    if stateOf(z) == "thump" then
        startWallSpout(rec, t)
        return
    end
    if not tg then return end
    if tg:getVehicle() ~= nil then return end   -- 차에 탄 표적: 스킬이 안 닿는다. 바닐라 추적에 맡긴다
    local d = dist(z:getX(), z:getY(), tg:getX(), tg:getY())
    if not sameFloor(tg, z) then
        -- 표적이 다른 층: 그 층으로 배니시 (랫스웜은 같은 층에서만)
        if t >= rec.nextVanish then startVanish(rec, tg, t, "floor") end
        return
    end
    local open = C.lineOpen(z:getX(), z:getY(), z:getZ(), tg:getX(), tg:getY(), tg:getZ())
    if t >= rec.nextVanish and d > C.VANISH_FAR and startVanish(rec, tg, t, "far") then return end
    if rec.dash or d > C.SWARM_MAX_DIST or not (open and d >= C.SWARM_MIN_DIST) then return end
    if t >= rec.nextSwarm then
        startSwarm(rec, tg, t, "target")
    elseif t >= rec.nextSnap and d <= C.SNAP_TILES and not isThrown(tg, t) then   -- 즉발 스웜은 6칸까지만 닿는다
        startSwarm(rec, tg, t, "target", true)
    end
end

local function stepCultist(rec, t)
    local z = rec.z
    if z:isDead() then
        drop(rec, "dead")
        return
    end
    -- 죽는 동작이 시작되기 전(일어나길 기다리는 중)에는 계속 막는다: 기어다니는 좀비가 되면 못 일어난다
    local fixed = (not rec.dying or not rec.dying.endAt) and C.keepStanding(z)
    if fixed then log("kept standing zid=" .. tostring(z:getOnlineID()) .. " was=" .. fixed) end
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
    -- 체력: 클라 적용기가 "설정 + 여유분" 을 넣은 걸 본 뒤부터 감시한다 (그 전엔 바닐라 체력이라 죽은 것으로 오인한다)
    if rec.dying then
        stepDeath(rec, t)
        return
    end
    local hp = z:getHealth()
    if not rec.armed then
        if hp > C.HP_BUFFER + 0.01 then
            rec.armed = true
            log("armed zid=" .. tostring(z:getOnlineID()) .. string.format(" hp=%.2f", hp - C.HP_BUFFER))
        end
    elseif hp <= C.HP_BUFFER then
        startDeath(rec, t, "health spent")
        return
    end
    if rec.struck then stepStruck(rec, t) end
    if rec.dash then stepDash(rec, t) end
    if rec.spout then stepSpout(rec, t) end
    if rec.bites then stepBites(rec, t) end
    if t >= rec.nextThink then
        rec.nextThink = t + 300
        think(rec, t)
    end
    -- 스파우트가 쉬지 않고 이어져도 보낸다. 릴리즈·배니시는 beatAt 을 동작 뒤로 미뤄 둔다
    if rec.field and t >= (rec.beatAt or 0) then
        rec.beatAt = t + FIELD_BEAT_MS
        sendField(rec, t)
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
    local d = rec and rec.dying
    if not d or not d.killed then
        -- 여유분까지 넘긴 즉사(턱 찌르기·차·불·관리자 등), 또는 동작 도중 죽음
        local how = "none"
        if d and d.burst then
            d.burst.at = math.min(d.burst.at, now() + KnoxPlagueRat.SPAWN_LEAD_MS)
            how = "burst moved up"
        elseif rec or C.isCultist(z) then
            -- 서 있다가 죽었으면 죽어 가는 몸에 너바나 동작을 튼다 (12-31 사용자). 클라의 죽은 좀비는 쓰러지는 동작이 끝나거나
            -- 사망 통지 5초 뒤에야 시체가 된다 (NetworkCharacterAI.setCorpse, ZombieOnGroundState). 그동안 Death 노드가 바닐라 쓰러짐을 덮는다.
            -- 누워서 죽었거나 이미 동작을 보낸 뒤면 쓰러지는 단계가 없다: 예전처럼 시체 자리에서 바로 터진다
            local s = stateOf(z)
            local down = (d and (d.floor or d.playAt)) or DEAD_FLOOR_STATES[s] or (not MP and z:isOnFloor())
            if down then
                nirvanaAt(z, now() + KnoxPlagueRat.SPAWN_LEAD_MS, "killed outright")
                how = "on floor, no clip"
            else
                z:setFallOnFront(true)   -- 이 뒤에 만들어지는 시체가 클립 끝 자세(엎드림)와 같게
                -- 클라가 동작을 끝내고 이 시체를 만들 때까지, 시체 칸에는 쥐 시체를 놓지 않는다 (KnoxPlagueRatServer.nirvana 주석)
                local csq = z:getCurrentSquare()
                local hold = { sx = csq and csq:getX() or math.floor(z:getX()), sy = csq and csq:getY() or math.floor(z:getY()),
                    untilMs = now() + C.seqMs("death") + DEAD_CORPSE_PAD_MS }
                nirvanaAt(z, now() + C.DEATH_BURST_MS, "killed outright (clip)", hold)
                send("DeadPlay", argsFor(z))
                how = "clip on dying body"
            end
            how = how .. " state=" .. s
        end
        log("killed outright zid=" .. tostring(z:getOnlineID()) .. " dying=" .. tostring(d ~= nil) .. " how=" .. how)
    end
    if rec then drop(rec, "dead event") end
end)

-- 한 틱에 여러 번 맞아도 무적이 풀리지 않게, 맞는 순간 다시 세운다 (피해 계산보다 먼저 불린다)
-- 밀치기는 무기가 맨손(BareHands)으로 온다. 총·폭발·멀리서 온 것은 배니시를 부르지 않는다
Events.OnWeaponHitCharacter.Add(function(attacker, target, weapon, _damage)
    local rec = _cult[target]
    if not rec then return end
    if rec.immune or rec.dying then
        target:setAvoidDamage(true)
        return
    end
    if not C.isMeleeHit(attacker, weapon) then return end
    if dist(attacker:getX(), attacker:getY(), target:getX(), target:getY()) > HIT_DRIFT then return end
    local t = now()
    if cancelSpout(rec, t, "hit by " .. tostring(attacker:getUsername())) then
        rec.busyUntil, rec.beatAt = t + C.SPOUT_BREAK_MS - 100, t
    end
    noteStruck(rec, attacker, t)
end)

--- 소유 클라가 알림: 이 컬티스트가 p 를 쫓고 있다. p 가 없으면 소리에 끌려 움직이는 중
function S.aggro(z, p)
    local rec = z and _cult[z]
    if not rec then return end
    local t = now()
    if p then rec.aggro, rec.aggroUntil = p, t + AGGRO_MS else rec.heardUntil = t + AGGRO_MS end
end

--- 소유 클라가 알림: 동작을 먼저 시작했다 (두리번거리기 대신 기도, 물기 대신 랫 스파우트). 서버가 뒤따라 진행하고 모두에게 방송한다
function S.started(z, seq, p, dx, dy)
    if not z or z:isDead() or not C.isCultist(z) then return end
    local t = now()
    local rec = _cult[z] or newRec(z, t)
    if rec.dying then return end
    if seq == "vanish" then
        -- 맞은 순간 비틀거림 대신 배니시를 틀었다. 보통은 서버도 같은 타격으로 이미 시작했다
        rec.struck = nil
        if rec.seq == "vanish" and t < rec.busyUntil then return end
        if t >= rec.nextVanish and C.validPlayer(p) and startVanish(rec, p, t, "struck", true) then return end
        local a = argsFor(z)
        a.seq, a.own, a.vl = "vanish", 1, math.max(1000, rec.nextVanish - t)
        send("Cancel", a)
        if rec.field then sendField(rec, t) end
        log("own vanish refused zid=" .. tostring(z:getOnlineID()) .. string.format(" cooldownLeft=%d", rec.nextVanish - t))
        return
    end
    if t < rec.busyUntil - OWN_GRACE_MS then
        if t - rec.beganAt > OWN_GRACE_MS then
            log("own start ignored: busy seq=" .. tostring(rec.seq) .. " wanted=" .. tostring(seq) .. " zid=" .. tostring(z:getOnlineID()))
            return
        end
        if rec.seq == "vanish" and rec.forced then return end   -- 이 배니시는 그 동작을 끊고 시작한다
        -- 서버가 막 건 스킬과 엇갈렸다. 소유 클라는 이미 다른 동작 중이라 그 스킬은 나오지 않는다
        rec.beatAt = t   -- 미뤄 둔 장판 알림을 바로 다시 보낸다
        log("own start replaces seq=" .. tostring(rec.seq) .. " zid=" .. tostring(z:getOnlineID()))
        if rec.seq == "swarm" or rec.seq == "swarmOnly" then rec.dash = nil end   -- 앞서 나간 파도는 그대로 둔다
        if rec.seq ~= seq then sendCancel(z, rec.seq) end
        if rec.seq == "vanish" then rec.immuneUntil, rec.nextVanish = 0, t + 1000 end
        if rec.seq == "swarm" then rec.nextSwarm = t + 1000 end
        if rec.seq == "swarmOnly" then rec.nextSnap = t + 1000 end
    end
    if seq == "release" then
        if rec.field then
            -- 막 다가와 장판을 아직 못 받은 클라가 소유자가 됐다. 기도하는 동안 다른 스킬을 걸지 않는다
            rec.seq, rec.beganAt, rec.busyUntil = "release", t, t + C.seqMs("release") + BUSY_PAD_MS
            sendField(rec, t)
        else
            startRelease(rec, t, "aggro")
        end
    elseif seq == "strike" and C.validPlayer(p) then
        -- 물 만큼 붙었으면 배니시가 먼저다. 클라가 막 시작한 스파우트는 배니시가 끊는다
        local c = rec.field and t >= rec.nextVanish and closePlayer(z)
        if c and startVanish(rec, c, t, "near", true) then return end
        startSpout(rec, p, t, "bite")
    elseif seq == "strike" then
        -- 두드리기(thump) 대신 시작한 스파우트: 상대가 없다. 보는 쪽 면을 부순다
        if rec.seq == "strike" and rec.spout and rec.spout.wall and t - rec.beganAt <= OWN_GRACE_MS then return end   -- 서버가 방금 같은 것을 시작했다
        startWallSpout(rec, t, dx, dy)
    end
end

--- 소유 클라가 알림: 죽는 중인데 밟혀 있어서 못 일어난다. C.DEATH_GETUP_MS 를 기다리지 않고 누운 채로 끝낸다
function S.pinned(z)
    local rec = z and _cult[z]
    local d = rec and rec.dying
    if not d then
        log("pinned ignored: not dying zid=" .. tostring(z and z:getOnlineID()))
        return
    end
    if d.floor or d.killed or d.endAt then return end   -- 이미 끝내는 중이거나 동작을 보냈다
    dieOnFloor(rec, now(), "stepped on, waited=" .. tostring(now() - d.since) .. "ms")
end

--- 소유 클라가 알림: 방송한 동작을 시작하지 못했다(좀비 상태가 안 맞음 등). 서버가 앞서 나간 것을 되돌린다
function S.rejected(z, seq)
    local rec = z and _cult[z]
    if not rec then return end
    local t = now()
    if seq == "death" then
        local d = rec.dying
        if not d or d.floor or d.killed then return end
        if d.burst or t - d.since >= C.DEATH_GETUP_MS then
            dieOnFloor(rec, t, "client could not play")
        else
            -- 소유 클라에서는 아직 누워 있다 (서버가 받는 상태 이름에는 누운 상태 일부가 없어 선 것으로 보인다): 잠시 뒤 다시 보낸다
            d.endAt, d.playAt = nil, nil
            d.retryAt = t + DEATH_RETRY_MS
            d.tries = (d.tries or 0) + 1
            log("death play refused by owner, retrying zid=" .. tostring(z:getOnlineID()) .. " tries=" .. tostring(d.tries)
                .. " waited=" .. tostring(t - d.since) .. "ms")
        end
        return
    end
    if rec.dying or rec.seq ~= seq then return end   -- 그새 소유 클라의 다른 동작으로 바뀌었다
    rec.busyUntil, rec.beatAt = t + 500, t
    if seq == "release" then
        rec.field = false
        rec.nextSwarm = 0
        send("FieldOff", argsFor(z))
    elseif seq == "recall" then
        rec.field = true
    elseif seq == "swarm" or seq == "swarmOnly" then
        rec.dash = nil
        if seq == "swarm" then rec.nextSwarm = t + 1000 else rec.nextSnap = t + 1000 end
    elseif seq == "strike" then
        rec.spout = nil
    elseif seq == "vanish" then
        rec.immuneUntil = 0
        rec.nextVanish = t + 1000
        local e = rec.struckWas
        if e and t < e.untilMs then
            rec.struck, rec.nextVanish = e, t + 300   -- 맞은 순간 넘어져서 못 틀었다: 일어나면 다시
        end
    end
    if seq ~= "release" and seq ~= "recall" then sendCancel(z, seq) end
    log("rolled back (client could not play) seq=" .. tostring(seq) .. " zid=" .. tostring(z:getOnlineID())
        .. " state=" .. stateOf(z) .. " field=" .. tostring(rec.field))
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
        if command == "Hit" then
            if player and args then S.hit(player, args) end
            return
        end
        if command == "Aim" then
            for z, _ in pairs(_cult) do
                if z:getOnlineID() == zid then
                    S.aim(z, tonumber(args["x"]), tonumber(args["y"]), tonumber(args["dx"]), tonumber(args["dy"]))
                    break
                end
            end
            return
        end
        if command == "VanishDest" then
            S.vanishDest(findZombie(zid), tonumber(args["x2"]), tonumber(args["y2"]), tonumber(args["z2"]), tonumber(args["dx2"]), tonumber(args["dy2"]))
            return
        end
        if command == "Aggro" then
            for z, _ in pairs(_cult) do
                if z:getOnlineID() == zid then
                    S.aggro(z, getPlayerByOnlineID(tonumber(args["pid"])))
                    break
                end
            end
        elseif command == "Started" then
            S.started(findZombie(zid), tostring(args["seq"]), getPlayerByOnlineID(tonumber(args["pid"])), tonumber(args["dx"]), tonumber(args["dy"]))
        elseif command == "Pinned" then
            -- 소유 클라만 보낸다 (client/KnoxVariants/cultist.lua M.update)
            for z, _ in pairs(_cult) do
                if z:getOnlineID() == zid then
                    S.pinned(z)
                    break
                end
            end
        elseif command == "Rejected" then
            -- 소유 클라만 보낸다 (client/KnoxVariants/cultist.lua onPlay)
            for z, _ in pairs(_cult) do
                if z:getOnlineID() == zid then
                    S.rejected(z, tostring(args["seq"]))
                    break
                end
            end
        end
    end)
end
