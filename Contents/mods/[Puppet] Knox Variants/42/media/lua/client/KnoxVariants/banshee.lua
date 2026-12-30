-- 밴시(비명 특수좀비) 클라 로직 (B42). 규칙·권위 분리는 shared/KnoxBanshee.lua 머리 주석.
--
--   M.update(z) : variants.lua applyVariant 가 밴시마다 매 좀비 업데이트에 부른다(모든 클라).
--                 느린 달리기 변수 세우기, 포효 진행, (소유 클라만) 비명 트리거 판단.
--   OnServerCommand Scream : 다른 클라가 소유한 밴시의 비명을 이 클라에서 재생(소리·모션·전달).
--   OnZombieDead : 단말마 소리(모든 클라), SP 면 월드사운드까지.
--   roarHit      : 비명마다 근처 플레이어에 달리기·전력질주 불가·통증·귀막기 (doScream·단말마에서, OnTick 으로 HIT_MS 뒤 해제).
--                  맞은 순간부터 HIT_IMMUNE_MS 동안은 다른 포효에 면역.
require "KnoxBanshee"
require "KnoxSlammer"
local B     = KnoxBanshee
local SLAM  = KnoxSlammer
-- One-shot lure for a zombie that heard the scream: same set the engine applies when a zombie hears a sound,
-- plus a non-forced spot when the target is within sight range. Returns "spotted" | "lure" | nil.
local NUDGE_SIGHT2 = 18 * 18
local function nudgeOnce(z, target)
    local st
    pcall(function() st = z:getCurrentState() end)
    if st == ZombieOnGroundState.instance() or st == ZombieGetUpState.instance() then return nil end
    local tx, ty, tz = math.floor(target:getX()), math.floor(target:getY()), math.floor(target:getZ())
    local lured = pcall(function()
        z:setTurnAlertedValues(tx, ty)
        z:pathToSound(tx, ty, tz)
        z:setLastHeardSound(tx, ty, tz)
    end)
    if not lured then return nil end
    local ddx, ddy = z:getX() - target:getX(), z:getY() - target:getY()
    if ddx * ddx + ddy * ddy <= NUDGE_SIGHT2 and pcall(function()
            z:faceThisObject(target)
            z:spotted(target, false)
        end) then
        return "spotted"
    end
    return "lure"
end
local LOG   = "[KnoxVariants][Banshee] "

local M = {}

local _st   = {}   -- [키] = 트리거 상태 (필드는 decide 위 주석). 소유 클라 판정용, 중계 수신 클라도 lastScream 기록
local _roar = {}   -- [키] = { z, t0, held, t }  포효 재생 중 (모든 클라)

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

-- 어드민 "좀비가 공격하지 않음"을 켠 사람은 표적으로 치지 않는다: 비명을 지르지 않고 쫓기만 한다
local function playerTarget(z)
    local t = z:getTarget()
    if t and instanceof(t, "IsoPlayer") and not t:isDead() and not t:isZombiesDontAttack() and t:getCurrentSquare() then return t end
    return nil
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

-- ── 비명 소리 ────────────────────────────────────────────────────────────────
-- playSound 는 클라 로컬 재생이라 각 클라가 각자 낸다.
local function playScream(z)
    local p = getPlayer()
    if p and p:hasTrait(CharacterTrait.DEAF) then return end
    local name = B.SOUNDS[ZombRand(#B.SOUNDS) + 1]
    local ok, err = pcall(function() z:playSound(name) end)
    if not ok then
        print(LOG .. "scream sound failed zid=" .. tostring(z:getOnlineID()) .. " err=" .. tostring(err))
    end
end

-- ── 표적 위치 전달 (스크리머 시절 그대로) ─────────────────────────────────────
-- 비명을 들은 자기 소유 좀비에게 "그 순간의" 플레이어 위치를 한 번 알린다 (nudgeOnce):
--   모두      = pathToSound 로 비명 시점의 플레이어 좌표로 유인
--   18타일 이내 = 추가로 spotted(target,false) 비강제 스팟 → 성공하면 엔진 추격 인계
-- 좀비는 소유 클라 권한이라 각 클라가 자기 소유 좀비만 고른다 → 모든 클라에서 돈다(서버 패킷 추가 없음).
--
-- 비명 청각 판정: WorldSoundManager.getSoundAttract(B42.21 :347) 재현.
-- 3D 거리(z 는 3배 가중) <= 반경 x 좀비별 청각 배율(착용 장비·날씨 포함),
-- 방이 다르면 x1.2, 한쪽이 실외면 추가 x1.4 감쇠 후 1 미만이면 들은 것.
local function heardScream(z, sx, sy, sz, sq0, wsm)
    local mult = 1.0
    pcall(function() mult = wsm:getHearingMultiplier(z) end)
    local r = B.SCREAM_RADIUS * mult
    local dx = z:getX() - sx
    local dy = z:getY() - sy
    local dz = (z:getZ() - sz) * 3.0
    local f = (dx * dx + dy * dy + dz * dz) / (r * r)
    if f > 1 then return false end
    local sq1 = z:getCurrentSquare()
    if sq0 and sq1 then
        local r0 = sq0:getRoom()
        local r1 = sq1:getRoom()
        if r0 ~= r1 then
            f = f * 1.2
            if r0 == nil or r1 == nil then f = f * 1.4 end
        end
    end
    return f < 1
end

-- 비명을 들은 자기 소유 좀비 목록.
-- 제외: 밴시 본인, 이미 표적이 있는 좀비(다른 대상을 쫓는 중), 원격 좀비,
-- 죽은척(fakeDead)/무력화(useless) 좀비.
local function collectScreamListeners(banshee)
    local list = {}
    local cell = getCell()
    local zlist = cell and cell:getZombieList()
    if not zlist then return list end
    local wsm = getWorldSoundManager()
    local sx = math.floor(banshee:getX())
    local sy = math.floor(banshee:getY())
    local sz = math.floor(banshee:getZ())
    local sq0 = banshee:getCurrentSquare()
    for i = 0, zlist:size() - 1 do
        local z = zlist:get(i)
        if z and z ~= banshee and not z:isDead() and z:getTarget() == nil
            and not z:isFakeDead() and not z:isUseless() then
            local remote = false
            pcall(function() remote = (isClient() and z:isRemoteZombie()) end)
            if not remote and heardScream(z, sx, sy, sz, sq0, wsm) then
                list[#list + 1] = z
            end
        end
    end
    return list
end

local function propagate(banshee, target, why)
    if not target then return end
    local ok, list = pcall(collectScreamListeners, banshee)
    if not ok then
        print(LOG .. "listener scan error: " .. tostring(list))
        return
    end
    local nS, nL = 0, 0
    for i = 1, #list do
        local r = nudgeOnce(list[i], target)
        if r == "spotted" then nS = nS + 1 elseif r == "lure" then nL = nL + 1 end
    end
    print(LOG .. "propagate zid=" .. tostring(banshee:getOnlineID()) .. " why=" .. tostring(why)
        .. " targetPid=" .. tostring(target:getOnlineID())
        .. " heard=" .. tostring(#list) .. " spotted=" .. tostring(nS) .. " lureOnly=" .. tostring(nL))
end

-- 월드사운드: 표적 플레이어 좌표에 낸다(밴시 자리에 내면 들은 좀비가 밴시 쪽으로 다시 경로를 튼다,
-- 가상 좀비에도 먹힌다). 소스를 nil 로 낸다: 소스가 좀비면 sourceIsZombie 가 서서 좀비가 전부 무시한다
-- (WorldSoundManager.java:615). MP 는 소유 클라 한 곳에서만 낸다(서버가 가상 좀비에 적용하고 중계).
local function worldSound(z, target, why)
    local src, at = z, "banshee"
    if target then src, at = target, "target" end
    local x, y, zz = math.floor(src:getX()), math.floor(src:getY()), math.floor(src:getZ())
    addSound(nil, x, y, zz, B.SCREAM_RADIUS, B.SCREAM_VOLUME)
    print(LOG .. "world sound zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why)
        .. " at=" .. at .. " " .. tostring(x) .. "," .. tostring(y) .. " radius=" .. tostring(B.SCREAM_RADIUS))
end

-- ── 포효 근접 피해 (달리기·전력질주 불가·통증·귀막기) ─────────────────────────────────
-- 규칙은 shared/KnoxBanshee.lua HIT_* 주석. 비명을 재생하는 클라마다 자기 화면의 밴시 위치로 판정한다.
-- 귀막기 모션은 이 클라가 아는 플레이어 전부(로컬 + 원격)에 걸고(애니 변수는 클라마다 따로라서),
-- 달리기·전력질주 불가·통증은 이 클라의 로컬 플레이어에게만 건다.
-- 달리기(allowRun)와 전력질주(allowSprint)는 엔진에서 따로 막힌다: 키보드 기본 설정의 Alt 전력질주는
-- 달리기 키를 거치지 않으므로(IsoPlayer.UpdateInputState) 둘 다 끈다.
-- 귀막기 = RightHandMask/LeftHandMask 에 EAR_MASK. 바닐라 손 물건 마스크 변수라 장비를 바꾸면 엔진이 지우므로
-- 유지 중엔 매 틱 다시 세우고, 끝나면 비운 뒤 resetModelNextFrame 으로 들고 있던 물건 마스크를 엔진이 되살리게 한다.
local _hit = {}      -- [IsoPlayer] = { untilMs, localP, restoreSprint, restoreRun }
local _immune = {}   -- [IsoPlayer] = 면역 끝 시각(ms). 맞은 순간부터 HIT_IMMUNE_MS (shared 주석)

local function setEarMask(p, v)
    p:setVariable("RightHandMask", v)
    p:setVariable("LeftHandMask", v)
end

-- 통증 곡선 (shared B.painTarget). SP 는 여기서 매 틱 돌리고, MP 는 서버가 돌린다(통증이 서버 권위).
-- MP 클라도 첫 값은 바로 넣어 반응이 늦어 보이지 않게 한다(곧 서버 동기화 값으로 덮인다).
local _pain = {}   -- [IsoPlayer] = { t0, floor }  SP 로컬 플레이어만

local function applyPain(p, now)
    local stats = p:getStats()
    local before = stats:get(CharacterStat.PAIN)
    if isClient() then
        sendClientCommand(B.NET, "RoarPain", {})   -- 서버가 곡선을 돌린다 (server/KnoxBansheeServer.lua)
    else
        local fresh = _pain[p] == nil
        _pain[p] = B.painStart(_pain[p], now, before)
        if fresh then
            print(LOG .. string.format("pain curve start player=%s floor=%.1f hold=%dms fall=%dms",
                tostring(p:getUsername()), _pain[p].floor, B.HIT_MS, B.HIT_PAIN_FALL_MS))
        end
    end
    stats:set(CharacterStat.PAIN, B.HIT_PAIN)
    p:setPainEffect(B.HIT_PAIN_EFFECT)
end

local function painTick(now)
    local done = nil
    for p, e in pairs(_pain) do
        local target = (not p:isDead()) and B.painTarget(e, now) or nil
        if target then
            p:getStats():set(CharacterStat.PAIN, target)
            p:setPainEffect(B.HIT_PAIN_EFFECT)
        else
            done = done or {}
            done[#done + 1] = p
        end
    end
    if done then
        for i = 1, #done do
            local p = done[i]
            local e = _pain[p]
            _pain[p] = nil
            p:setPainEffect(0)
            print(LOG .. string.format("pain curve end player=%s floor=%.1f pain=%.1f",
                tostring(p:getUsername()), e.floor, p:getStats():get(CharacterStat.PAIN)))
        end
    end
end

-- 첫 피격 신음. 바닐라 통증 무들 신음은 120 업데이트마다만 검사해 짧은 통증엔 놓칠 수 있다(shared 주석).
local function painVoice(p)
    local ok, err = pcall(function() p:transmitPlayerVoiceSound(B.HIT_VOICE) end)
    print(LOG .. "pain voice player=" .. tostring(p:getUsername()) .. " sound=" .. B.HIT_VOICE
        .. " ok=" .. tostring(ok) .. (ok and "" or (" err=" .. tostring(err))))
end

local function hitPlayer(p, z, why, d)
    local now = getTimestampMs()
    local imm = _immune[p]
    if imm and now < imm then
        print(LOG .. "roar hit immune zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why)
            .. " player=" .. tostring(p:getUsername()) .. " leftMs=" .. tostring(imm - now)
            .. string.format(" dist=%.1f", d))
        return
    end
    _immune[p] = now + B.HIT_IMMUNE_MS
    local e = _hit[p]
    local fresh = e == nil
    if fresh then
        e = { localP = p:isLocalPlayer() }
        _hit[p] = e
        -- 다른 코드(튜토리얼 등)가 이미 막아 둔 달리기·전력질주는 끝날 때 풀지 않는다
        e.restoreSprint = e.localP and p:isAllowSprint()
        e.restoreRun = e.localP and p:isAllowRun()
    end
    e.untilMs = now + B.HIT_MS
    setEarMask(p, B.EAR_MASK)
    if e.localP then
        p:setAllowSprint(false)
        p:setAllowRun(false)
        p:setMoodleCantSprint(true)
        applyPain(p, now)
        if fresh then painVoice(p) end
    end
    print(LOG .. "roar hit zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why)
        .. " player=" .. tostring(p:getUsername()) .. " local=" .. tostring(e.localP)
        .. string.format(" dist=%.1f", d) .. " fresh=" .. tostring(fresh)
        .. " moving=" .. tostring(p:getVariableBoolean("ismoving")))
end

-- 이 클라가 아는 플레이어 (MP 클라: 접속자 목록, SP: 자기 자신)
local function knownPlayers()
    local list, seen = {}, {}
    local function add(p)
        if p and not seen[p] and not p:isDead() then
            seen[p] = true
            list[#list + 1] = p
        end
    end
    local op = getOnlinePlayers()
    if op then
        for i = 0, op:size() - 1 do add(op:get(i)) end
    end
    add(getPlayer())
    return list
end

local function roarHit(z, why)
    if why == "death" and not B.HIT_ON_DEATH then return end
    local zx, zy, zz = z:getX(), z:getY(), math.floor(z:getZ())
    local r2 = B.HIT_RADIUS * B.HIT_RADIUS
    local players = knownPlayers()
    for i = 1, #players do
        local p = players[i]
        if math.floor(p:getZ()) == zz and not p:isZombiesDontAttack() then
            local dx, dy = p:getX() - zx, p:getY() - zy
            local d2 = dx * dx + dy * dy
            if d2 <= r2 then
                local ok, err = pcall(hitPlayer, p, z, why, math.sqrt(d2))
                if not ok then print(LOG .. "roar hit error: " .. tostring(err)) end
            end
        end
    end
end

local function hitEnd(p, e, why)
    setEarMask(p, "")
    p:resetModelNextFrame()
    if e.localP then
        if e.restoreSprint then p:setAllowSprint(true) end
        if e.restoreRun then p:setAllowRun(true) end
        p:setMoodleCantSprint(false)
    end
    print(LOG .. "roar hit end player=" .. tostring(p:getUsername()) .. " why=" .. why
        .. " sprintRestored=" .. tostring(e.restoreSprint == true)
        .. " runRestored=" .. tostring(e.restoreRun == true))
end

local function hitTick()
    local now = getTimestampMs()
    local expired = nil
    for p, t in pairs(_immune) do
        if now >= t or p:isDead() then
            expired = expired or {}
            expired[#expired + 1] = p
        end
    end
    if expired then
        for i = 1, #expired do _immune[expired[i]] = nil end
    end
    painTick(now)
    local done = nil
    for p, e in pairs(_hit) do
        if p:isDead() or now >= e.untilMs then
            done = done or {}
            done[#done + 1] = p
        else
            if p:getVariableString("RightHandMask") ~= B.EAR_MASK
                or p:getVariableString("LeftHandMask") ~= B.EAR_MASK then
                setEarMask(p, B.EAR_MASK)
            end
            if e.localP then
                if p:isAllowSprint() then p:setAllowSprint(false) end
                if p:isAllowRun() then p:setAllowRun(false) end
                p:setMoodleCantSprint(true)   -- 바닐라 무들 타이머(300 업데이트)가 먼저 끄지 않게 계속 세운다
            end
        end
    end
    if done then
        for i = 1, #done do
            local p = done[i]
            local e = _hit[p]
            _hit[p] = nil
            local ok, err = pcall(hitEnd, p, e, p:isDead() and "dead" or "timeout")
            if not ok then print(LOG .. "roar hit end error: " .. tostring(err)) end
        end
    end
end
Events.OnTick.Add(hitTick)

-- ── 포효 모션 ────────────────────────────────────────────────────────────────
local function faceTo(z, t)
    local dx, dy = t:getX() - z:getX(), t:getY() - z:getY()
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.001 then return end
    z:setTargetAndCurrentDirection(dx / len, dy / len)
end

local function endRoar(k, e, why)
    _roar[k] = nil
    local z = e.z
    if z then
        z:setVariable(B.VAR_ROAR, false)
        z:clearVariable(B.VAR_PROGRESS)
    end
    local how = "-"
    if e.held and z and not z:isDead() and not z:isOnFloor() and not z:isKnockedDown() and SLAM.resumeVanilla then
        local raw, h = SLAM.resumeVanilla(z)
        how = tostring(raw) .. " -> " .. tostring(h)
    end
    print(LOG .. "roar end zid=" .. tostring(z and z:getOnlineID()) .. " why=" .. tostring(why)
        .. " held=" .. tostring(e.held) .. " resume=" .. how)
end

local function startRoar(z, t)
    local k = zkey(z)
    if _roar[k] then return end
    _roar[k] = { z = z, t0 = getTimestampMs(), held = false, t = t }
    z:setVariable(B.VAR_PROGRESS, B.roarProgress(0))
    z:setVariable(B.VAR_ROAR, true)
end

local function roarTick(z, k)
    local e = _roar[k]
    if not e then return end
    e.z = z
    local el = getTimestampMs() - e.t0
    if el >= B.ROAR_MS then
        endRoar(k, e, "done")
        return
    end
    -- 애니 변수는 다른 코드나 좀비 재로드로 지워질 수 있어 계속 세운다
    z:setVariable(B.VAR_PROGRESS, B.roarProgress(el))   -- 구간별 시간 곡선 (shared ROAR_CURVE)
    if not z:getVariableBoolean(B.VAR_ROAR) then z:setVariable(B.VAR_ROAR, true) end
    if not isOwner(z) then
        e.held = false   -- 소유권이 넘어가면 새 소유 클라 몫
        return
    end
    local st = stateOf(z)
    if z:isOnFloor() or z:isKnockedDown() or not B.HOLD_STATES[st or ""] then
        -- 맞아서 비틀거리거나 넘어짐 등 다른 상태로 넘어감: 바닐라가 끝내게 손을 뗀다
        e.held = false
        endRoar(k, e, "interrupted state=" .. tostring(st))
        return
    end
    if SLAM.holdAI and SLAM.holdAI(z) then
        e.held = true
    elseif not e.holdFailLogged then
        e.holdFailLogged = true
        print(LOG .. "hold unavailable zid=" .. tostring(z:getOnlineID()))
    end
    if e.t and not e.t:isDead() then faceTo(z, e.t) end
end

-- ── 비명 한 번 ───────────────────────────────────────────────────────────────
-- owner: 이 클라가 결정한 비명이면 true (월드사운드는 소유 클라만)
local function doScream(z, why, target, motion, owner)
    playScream(z)
    if motion then startRoar(z, target) end
    roarHit(z, why)
    propagate(z, target, why)
    if owner then worldSound(z, target, why) end
    print(LOG .. "scream zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(why)
        .. " motion=" .. tostring(motion) .. " owner=" .. tostring(owner)
        .. " state=" .. tostring(z:getCurrentActionContextStateName())
        .. " target=" .. tostring(target and target:getUsername()))
end

-- ── 소유 클라 트리거 ──────────────────────────────────────────────────────────
-- 규칙은 shared/KnoxBanshee.lua 머리 주석. 상태 s 필드:
--   hadPlayer  표적을 잡은 상태인지 (spot 판정)
--   sampleT/sampleD/saw  1초 표본 (flee 판정)
--   chaseT0/chaseD0      chase 기준점
--   lastScream           마지막 비명 시각 (종류 무관, 중계 수신 포함)
--   nearNext             near 다음 발동 가능 시각
--   nextFlee             flee 쿨다운 끝
--   pending              { why, detail, t0 }  일시 차단 중 보류된 spot/flee
--   nearWaitLogged       near 가 차단 때문에 기다리는 중 로그를 이미 찍었는지

local function rollNear(now)
    return now + B.NEAR_ROAR_MIN_MS + ZombRand(B.NEAR_ROAR_MAX_MS - B.NEAR_ROAR_MIN_MS + 1)
end

-- 비명을 지른(또는 중계로 받은) 시각을 기록한다. 소유권이 넘어와도 간격·주기가 이어진다.
local function noteScream(s, now)
    s.lastScream = now
    s.nearNext = rollNear(now)
    s.chaseT0 = now
    s.chaseD0 = nil   -- 다음 표본에서 그때 거리로 다시 잡는다
    s.pending = nil
    s.nearWaitLogged = nil
end

-- 지금 지를 수 없는 이유 (없으면 nil)
local function blockReason(z, k, st)
    if _roar[k] then return "roaring" end
    if z:isOnFloor() then return "onFloor" end
    if z:isKnockedDown() then return "knockedDown" end
    if z:isFakeDead() then return "fakeDead" end
    if st == "attack" then return "attack" end
    return nil
end

local function fire(z, s, why, detail, t, st, now, d)
    if s.lastScream and now - s.lastScream < B.MIN_GAP_MS then
        print(LOG .. why .. " skipped (min gap) zid=" .. tostring(z:getOnlineID()) .. " " .. tostring(detail))
        return false
    end
    noteScream(s, now)
    s.chaseD0 = d
    if why == "flee" then
        s.nextFlee = now + B.FLEE_COOLDOWN_MIN + ZombRand(B.FLEE_COOLDOWN_MAX - B.FLEE_COOLDOWN_MIN + 1)
    end
    local motion = B.HOLD_STATES[st or ""] == true
    print(LOG .. "trigger zid=" .. tostring(z:getOnlineID()) .. " why=" .. why .. " " .. tostring(detail)
        .. " state=" .. tostring(st) .. " motion=" .. tostring(motion))
    doScream(z, why, t, motion, true)
    if isClient() then
        sendClientCommand(B.NET, "Scream", { zid = z:getOnlineID(), why = why, tid = t:getOnlineID(), motion = motion })
    end
    return true
end

local function decide(z, k)
    local s = _st[k]
    if not s then s = { owned = true }; _st[k] = s end   -- 처음부터 내 소유(갓 스폰 등): 평소대로 spot
    -- 남의 소유로 본 적 있는 밴시를 넘겨받음 (M.update 가 owned=false 로 표시해 둔다)
    local inherited = s.owned ~= true
    s.owned = true
    local t = playerTarget(z)
    local now = getTimestampMs()
    if not t then
        if s.pending then
            print(LOG .. "pending dropped zid=" .. tostring(z:getOnlineID()) .. " why=" .. tostring(s.pending.why)
                .. " reason=target lost")
            s.pending = nil
        end
        s.hadPlayer, s.sampleD, s.saw = false, nil, nil
        s.nearWaitLogged = nil
        return
    end
    local dx, dy = t:getX() - z:getX(), t:getY() - z:getY()
    local d = math.sqrt(dx * dx + dy * dy)
    local inNear = math.floor(t:getZ()) == math.floor(z:getZ()) and d <= B.NEAR_RADIUS
    local st = stateOf(z)
    local block = blockReason(z, k, st)

    -- MP: 중계를 못 받은 채(발견 기록 없음) 표적이 이미 있는 밴시를 넘겨받음 → spot 없이 상태만 잡는다.
    -- (2026-12-08) 예전엔 "이 클라 첫 판정에 표적이 있으면"으로 판정해 갓 소환된 밴시의 spot 까지 막았다
    if inherited and not s.hadPlayer and s.lastScream == nil then
        s.hadPlayer, s.sampleT, s.sampleD, s.saw = true, now, d, z:CanSee(t)
        s.chaseT0, s.chaseD0 = now, d
        s.nearNext = rollNear(now)
        print(LOG .. "owner init with target zid=" .. tostring(z:getOnlineID()) .. " (spot suppressed)"
            .. string.format(" dist=%.1f", d))
        return
    end

    local why, detail = nil, nil
    if not s.hadPlayer then
        s.hadPlayer, s.sampleT, s.sampleD, s.saw = true, now, d, z:CanSee(t)
        s.chaseT0, s.chaseD0 = now, d
        if not s.nearNext or s.nearNext < now then s.nearNext = rollNear(now) end
        why, detail = "spot", string.format("dist=%.1f", d)
    elseif now - (s.sampleT or 0) >= B.SAMPLE_MS then
        local saw = z:CanSee(t)
        local away = d >= B.FLEE_DIST and s.sampleD ~= nil and d > s.sampleD + B.FLEE_GROW
        local lost = s.saw == true and not saw
        local prevD = s.sampleD
        s.sampleT, s.sampleD, s.saw = now, d, saw
        -- chase 기준점: NEAR_RADIUS 안·차단 중이거나 CHASE_CLOSE 칸 이상 좁혔으면 지금으로 다시 잡는다
        if inNear or block or s.chaseD0 == nil or d <= s.chaseD0 - B.CHASE_CLOSE then
            s.chaseT0, s.chaseD0 = now, d
        end
        if (away or lost) and now >= (s.nextFlee or 0) then
            why = "flee"
            detail = (away and "away" or "lost sight") .. string.format(" dist=%.1f prev=%.1f", d, prevD or -1)
        elseif now - (s.chaseT0 or now) >= B.CHASE_WINDOW_MS then
            why = "chase"
            detail = string.format("dist=%.1f from=%.1f over=%dms", d, s.chaseD0 or -1, now - s.chaseT0)
        end
    end

    -- spot/flee/chase 이벤트
    if why then
        if block then
            if why == "chase" then
                -- 차단 중엔 기준점이 다시 잡히므로 여기 오지 않지만, 혹시 오면 버린다
                return
            end
            if not s.pending then
                s.pending = { why = why, detail = detail, t0 = now }
                print(LOG .. "pending zid=" .. tostring(z:getOnlineID()) .. " why=" .. why .. " block=" .. block
                    .. " " .. tostring(detail))
            end
            return
        end
        if fire(z, s, why, detail, t, st, now, d) then return end
    end

    -- 보류된 spot/flee
    if s.pending then
        local p = s.pending
        if now - p.t0 > B.PENDING_MS then
            print(LOG .. "pending dropped zid=" .. tostring(z:getOnlineID()) .. " why=" .. p.why
                .. " reason=timeout block=" .. tostring(block))
            s.pending = nil
        elseif not block then
            s.pending = nil
            if fire(z, s, p.why, tostring(p.detail) .. " pendingMs=" .. tostring(now - p.t0), t, st, now, d) then
                return
            end
        end
    end

    -- near 주기 포효
    if inNear and s.nearNext and now >= s.nearNext then
        if block then
            if not s.nearWaitLogged then
                s.nearWaitLogged = true
                print(LOG .. "near waiting zid=" .. tostring(z:getOnlineID()) .. " block=" .. block
                    .. string.format(" dist=%.1f", d))
            end
            return
        end
        local late = now - s.nearNext
        fire(z, s, "near", string.format("dist=%.1f lateMs=%d", d, late), t, st, now, d)
    end
end

-- 뛰좀 저절로 넘어지기는 variants.lua NO_TRIP_KIND(KVNoTrip → AnimSets/zombie/bumped/KnoxNoTrip.xml)가 막는다.
-- (2026-12-08) 예전엔 여기서 BumpType="trippingFromSprint" 를 Lua 로 지웠는데, 이미 bumped 상태에 들어간 뒤 지워지는 경우가
-- 있었고(로그 "sprint trip cancelled ... state=bumped"), 그러면 bumped 노드 조건이 사라져 상태를 못 빠져나가 밴시가
-- 제자리에 굳었다(영상 2026.12.08 09.23.39 약 27초간). 노드 선택 방식은 타이밍 경쟁이 없다.

function M.update(z)
    -- 느린 달리기 노드 조건·속도 (애니 변수는 네트워크로 안 가서 모든 클라가 매 틱 세운다)
    z:setVariable(B.VAR_SELF, true)
    z:setVariable(B.VAR_SPEED, B.SPEED)
    z:setVariable(B.VAR_LUNGE, B.LUNGE_SPEED)
    local k = zkey(z)
    roarTick(z, k)
    if isOwner(z) then
        decide(z, k)
    else
        -- 소유권 이전 구분용 표시 (decide 의 inherited)
        local s = _st[k]
        if not s then _st[k] = { owned = false } elseif s.owned then s.owned = false end
    end
end

-- 다른 종류로 (재)초기화될 때 남은 밴시 변수를 지운다 (variants.lua initVariant)
function M.clearVars(z)
    z:setVariable(B.VAR_SELF, false)
    z:setVariable(B.VAR_ROAR, false)
end

-- ── 서버 중계 수신 (MP, 비소유 클라) ───────────────────────────────────────────
Events.OnServerCommand.Add(function(module, command, args)
    if module ~= B.NET or command ~= "Scream" then return end
    local zid = tonumber(args and args["zid"])
    local z = zid and findZombie(zid)
    if not z or z:isDead() then
        print(LOG .. "relay ignored: zombie not here zid=" .. tostring(zid))
        return
    end
    if not B.isBanshee(z) then
        print(LOG .. "relay ignored: not banshee zid=" .. tostring(zid))
        return
    end
    local tid = tonumber(args["tid"])
    local t = tid and getPlayerByOnlineID(tid) or nil
    if t and t:isDead() then t = nil end
    doScream(z, args["why"], t, args["motion"] == true, false)
    -- 소유권을 넘겨받으면 이어서 판정하도록 마지막 비명·발견 여부를 기록 (shared [MP 소유권 이전])
    local k = zkey(z)
    local s = _st[k]
    if not s then s = { owned = false }; _st[k] = s end
    noteScream(s, getTimestampMs())
    if t then s.hadPlayer = true end
end)

-- ── 단말마 (죽음의 메아리) ─────────────────────────────────────────────────────
Events.OnZombieDead.Add(function(z)
    if not B.isBanshee(z) then return end
    local k = zkey(z)
    _st[k] = nil
    _roar[k] = nil
    local t = playerTarget(z)
    playScream(z)
    roarHit(z, "death")
    propagate(z, t, "death")
    if not isClient() and not isServer() then
        worldSound(z, t, "death")   -- SP. MP 는 서버(KnoxBansheeServer.lua)가 낸다
    end
    print(LOG .. "death scream zid=" .. tostring(z:getOnlineID()) .. " target=" .. tostring(t and t:getUsername()))
end)

return M
