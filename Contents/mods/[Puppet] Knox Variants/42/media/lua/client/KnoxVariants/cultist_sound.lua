-- 컬티스트 효과음 (B42, 클라 전용). 음원 = media/sound/KnoxCultist_*.ogg, 등록 = scripts/Knox_cultist_sounds.txt
--
-- 쥐 연출은 클라마다 자기 화면에 따로 그리므로 소리도 클라마다 따로 낸다. playSound 는 MP 에서 다른 클라에 다시 방송해
-- 인원수만큼 겹쳐 들리므로 쓰지 않고, 방송하지 않는 playSoundImpl 만 쓴다.
--
-- 쥐 소리는 cultist_ratfield.lua 의 기록(장판·파도·쥐기둥·시체)을 매 틱 읽어 정해진 시각에 낸다.
-- 기록이 사라지면(취소·언로드) 소리도 멈추므로, 스킬이 끊기는 경로마다 따로 끌 필요가 없다.
--   장판   : 풀려날 때 RatPour, 도는 동안 RatField(반복. 회수·배니시로 줄어들면 같이 작아진다), 회수 Recall,
--            배니시 VanishCollapse(출발지) -> VanishRise -> VanishBurst(도착지)
--   파도   : SwarmCue 또는 SnapCue -> SwarmSlam -> SwarmWave 또는 SnapWave (파도를 따라 움직인다)
--   쥐기둥 : SpoutGather -> SpoutBurst. 취소되면 RatScatter
--   시체   : NirvanaBurst -> NirvanaRain
-- 몸에서 나는 소리(기도 Pray, 마지막 숨 NirvanaPrelude)는 cultist.lua 가 동작을 시작할 때 S.skill 로 알린다.
-- 물리는 소리 RatBite 는 cultist_throw.lua 가 맞은 사람에게 붙인다 (S.bites).
-- 음량은 음원 파일에 구워 넣는다. 여기의 setVolume 은 커지고 작아지는 연출에만 쓴다.
if isServer() then return end

require "KnoxClock"
require "KnoxCultist"
KnoxCultistSound = KnoxCultistSound or {}
local S   = KnoxCultistSound
local C   = KnoxCultist
local LOG = "[KnoxVariants][CultistSound] "
local PRE = "KnoxCultist_"

local LATE_S     = 0.5     -- 정해진 시각을 이만큼 넘겼으면 내지 않는다 (나중에 다가와 도중부터 보는 경우)
local RETRY_MS   = 2000    -- 반복음을 못 틀었을 때 다시 해 보기까지
local BITE_FADE_MS = 200
local RISE_T0    = 1000    -- cultist_ratfield.lua 의 RISE_T0 과 같다 (T 가 이보다 크면 라이즈로 깔린 장판)

local ONE_SHOT = { release = "Pray", death = "NirvanaPrelude" }
local NAMES = { "Pray", "RatPour", "RatField", "SwarmCue", "SwarmSlam", "SwarmWave", "SnapCue", "SnapWave", "SpoutGather", "SpoutBurst",
    "RatScatter", "VanishCollapse", "VanishRise", "VanishBurst", "NirvanaPrelude", "NirvanaBurst", "NirvanaRain", "Recall", "RatBite" }

local _live  = {}   -- 배열: { name, em, h, owner, hold, pos }  자리에서 난 소리. hold = 주인이 사라지면 멈춘다
local _loops = {}   -- [장판 기록] = { z, h, retryAt }
local _bites = {}   -- [IsoPlayer] = { h, untilMs }
local _tick  = 0

local function say(name, h, x, y)
    print(LOG .. "play " .. name .. string.format(" x=%.1f y=%.1f", x, y) .. " ok=" .. tostring(h ~= nil and h ~= 0))
end

-- 한 번 나는 소리. pos() 가 있으면 매 틱 그 자리로 옮긴다
local function shot(name, x, y, h, owner, hold, pos)
    local em = getWorld():getFreeEmitter(x, y, h)
    local ref = em:playSoundImpl(PRE .. name, false, nil)
    say(name, ref, x, y)
    if ref == nil or ref == 0 then return end
    _live[#_live + 1] = { name = name, em = em, h = ref, owner = owner, hold = hold, pos = pos }
end

-- 기록 o 의 시각 el 이 at 을 지나는 순간 한 번만 true
local function due(o, name, el, at)
    if el < at then return false end
    o.snd = o.snd or {}
    if o.snd[name] then return false end
    o.snd[name] = true
    return el < at + LATE_S
end

local function stopOwned(o)
    for i = 1, #_live do
        local l = _live[i]
        if l.owner == o and l.em:isPlaying(l.h) then l.em:stopSoundLocal(l.h) end
    end
end

local function clamp01(v)
    return math.max(0, math.min(1, v))
end

-- ── 장판 ────────────────────────────────────────────────────────────────────
-- 도는 쥐가 얼마나 있는지 (0~1). 셰이더에서 쥐가 풀리고 회수되는 시각에 맞춘다
local function fieldLevel(f, now)
    if f.s0 then return clamp01(1 - (now - f.s0) / 1400) end
    if f.sw0 then return clamp01(1 - (now - f.sw0) / 1400) end   -- 랫스웜: 거뒀다가 다시 풀린다
    if f.col0 then return clamp01(1 - ((now - f.col0) / 1000 - 0.5) / 2.2) end
    if f.rise0 then return clamp01(((now - f.rise0) / 1000 - 1.95) / 0.8) end
    return clamp01(((now - f.t0) / 1000 - 1.2) / 0.9)
end

local function stopLoop(l)
    if l.h then l.z:getEmitter():stopSoundLocal(l.h) end
    l.h = nil
end

local function stepLoop(f, now)
    local z = f.z
    if not z or z:isDead() or not z:getCurrentSquare() then return end
    local l = _loops[f]
    if not l then
        l = { z = z, retryAt = 0 }
        _loops[f] = l
    end
    l.tick = _tick
    local v = fieldLevel(f, now)
    if v <= 0 then
        stopLoop(l)
        return
    end
    local em = z:getEmitter()
    if l.h and not em:isPlaying(l.h) then l.h = nil end
    if not l.h then
        if now < l.retryAt then return end
        l.retryAt = now + RETRY_MS
        local h = em:playSoundImpl(PRE .. "RatField", nil)
        say("RatField", h, z:getX(), z:getY())
        if h == nil or h == 0 then return end
        l.h = h
    end
    em:setVolume(l.h, v)
end

local function stepField(f, now)
    f.sndTick = _tick
    local pos = function() return f.x, f.y, f.h end
    local T = (now - f.t0) / 1000
    if T < RISE_T0 and due(f, "RatPour", T, 0.25) then shot("RatPour", f.x, f.y, f.h, f, true, pos) end
    if f.s0 and not f.quiet and due(f, "Recall", (now - f.s0) / 1000, 0) then shot("Recall", f.x, f.y, f.h, f, false, nil) end
    if f.col0 and due(f, "VanishCollapse", (now - f.col0) / 1000, 0) then shot("VanishCollapse", f.x, f.y, f.h, f, true, nil) end
    if f.rise0 then
        local r = (now - f.rise0) / 1000
        if due(f, "VanishRise", r, 0.1) then shot("VanishRise", f.x, f.y, f.h, f, true, pos) end
        if due(f, "VanishBurst", r, 1.95) then shot("VanishBurst", f.x, f.y, f.h, f, false, nil) end
    end
    stepLoop(f, now)
end

-- ── 파도 ────────────────────────────────────────────────────────────────────
local function stepWave(w, now)
    w.sndTick = _tick
    local s = (now - w.s0) / 1000
    local start = w.few and C.SNAP_SKIP_S or 0
    local cue = w.few and "SnapCue" or "SwarmCue"
    if due(w, cue, s, start) then
        shot(cue, w.x, w.y, w.h, w, true, function() return w.x, w.y, w.h end)
    end
    if w.off and s < C.DASH_OUT_A_S then return end
    if due(w, "SwarmSlam", s, C.DASH_OUT_A_S - 0.01) then shot("SwarmSlam", w.x, w.y, w.h, w, false, nil) end
    local run = w.few and "SnapWave" or "SwarmWave"
    if due(w, run, s, C.DASH_OUT_A_S) then
        -- 파도 앞머리보다 조금 뒤를 따라간다
        shot(run, w.x, w.y, w.h, w, true, function()
            local snap = w.few == true
            local d = C.dashReach((KnoxClock.now() - w.s0) / 1000 - C.DASH_OUT_A_S, snap) - 1
            d = math.max(0, math.min(snap and C.SNAP_TILES or C.DASH_TILES, d))
            return w.x + w.dx * d, w.y + w.dy * d, w.h
        end)
    end
end

-- ── 쥐기둥 ──────────────────────────────────────────────────────────────────
local ERUPT_S = 0.4   -- 자리를 잡은 뒤 솟기 시작할 때까지 (셰이더 geyser)
local function stepSpout(e, now)
    e.sndTick = _tick
    if e.back then
        if due(e, "RatScatter", (now - e.back) / 1000, 0) then
            stopOwned(e)
            shot("RatScatter", e.x, e.y, e.h, nil, false, nil)
        end
        return
    end
    local g = (now - e.t0) / 1000
    if due(e, "SpoutGather", g, 0) then shot("SpoutGather", e.x, e.y, e.h, e, true, nil) end
    if due(e, "SpoutBurst", g, ERUPT_S) then shot("SpoutBurst", e.x, e.y, e.h, e, false, nil) end
end

-- ── 너바나 ──────────────────────────────────────────────────────────────────
-- 죽은 쥐는 터진 뒤 0.55~1.06초에 떨어진다 (셰이더 nirvana). 음원은 그 0.5초 지점부터다
local function stepLitter(e, now)
    local g = (now - e.t0) / 1000
    if due(e, "NirvanaBurst", g, 0) then shot("NirvanaBurst", e.x, e.y, e.h, nil, false, nil) end
    if due(e, "NirvanaRain", g, 0.5) then shot("NirvanaRain", e.x, e.y, e.h, nil, false, nil) end
end

-- ── 몸에서 나는 소리 ────────────────────────────────────────────────────────
--- 동작 e 가 시작했다 (cultist.lua M.play)
function S.skill(z, seq, e)
    local name = ONE_SHOT[seq]
    if not name then return end
    shot(name, z:getX(), z:getY(), z:getZ(), e, false, function() return z:getX(), z:getY(), z:getZ() end)
end

--- 동작 e 가 도중에 끊겼다
function S.skillCut(e)
    stopOwned(e)
end

--- 스킬을 쓰는 동안 바닐라 좀비 울음을 끈다 (슬래머의 예고와 같은 방법)
function S.muteGroan(z)
    pcall(function()
        local h = z.vocalEvent
        if h ~= nil and h ~= 0 then
            z:getEmitter():stopSoundLocal(h)
            z.vocalEvent = 0
        end
    end)
end

-- ── 물리는 소리 ─────────────────────────────────────────────────────────────
--- 맞은 순간부터 물림이 끝날 때까지 맞은 사람에게서 난다. kind = "spout" | "swept" | "snap"(즉발 스웜), along = 랫스웜에서 컬티스트까지의 거리
function S.bites(p, kind, along)
    local ms = C.CLIP_MS.Strike - C.SPOUT_HIT_MS
    if kind ~= "spout" then
        local snap = kind == "snap"
        local _, _, endS = C.dashOf(snap)
        ms = (endS - KnoxCultistThrow.waveTime(along or 0, snap)) * 1000
    end
    if ms <= 0 then return end
    local b = _bites[p]
    if b then
        b.untilMs = math.max(b.untilMs, KnoxClock.now() + ms)
        return
    end
    local h = p:getEmitter():playSoundImpl(PRE .. "RatBite", nil)
    say("RatBite", h, p:getX(), p:getY())
    if h == nil or h == 0 then return end
    _bites[p] = { h = h, untilMs = KnoxClock.now() + ms }
end

local function stepBites(now)
    local ended = nil
    for p, b in pairs(_bites) do
        local left = b.untilMs - now
        if left <= 0 or p:isDead() then
            ended = ended or {}
            ended[#ended + 1] = p
        else
            p:getEmitter():setVolume(b.h, clamp01(left / BITE_FADE_MS))
        end
    end
    if not ended then return end
    for i = 1, #ended do
        local p = ended[i]
        p:getEmitter():stopSoundLocal(_bites[p].h)
        _bites[p] = nil
    end
end

-- ── 매 틱 ───────────────────────────────────────────────────────────────────
-- 끝난 소리를 치우고, 주인이 사라진 소리를 멈추고, 움직이는 소리를 옮긴다.
-- 이미터는 비면 엔진이 거둬 다른 소리에 다시 쓴다. 내 소리가 나고 있을 때만 건드린다
local function stepLive()
    if #_live == 0 then return end
    local keep = {}
    for i = 1, #_live do
        local l = _live[i]
        if l.em:isPlaying(l.h) then
            if l.hold and l.owner.sndTick ~= _tick then
                l.em:stopSoundLocal(l.h)
            else
                if l.pos then
                    local x, y, h = l.pos()
                    l.em:setPos(x, y, h)
                end
                keep[#keep + 1] = l
            end
        end
    end
    _live = keep
end

local function stepLoops()
    local gone = nil
    for f, l in pairs(_loops) do
        if l.tick ~= _tick then
            gone = gone or {}
            gone[#gone + 1] = f
        end
    end
    if not gone then return end
    for i = 1, #gone do
        stopLoop(_loops[gone[i]])
        _loops[gone[i]] = nil
    end
end

local _errors = 0
local function update()
    _tick = _tick + 1
    local now = KnoxClock.now()
    local fields, waves, spouts, litters = KnoxCultistRatField.records()
    for _, f in pairs(fields) do stepField(f, now) end
    for i = 1, #waves do stepWave(waves[i], now) end
    for i = 1, #spouts do stepSpout(spouts[i], now) end
    for i = 1, #litters do stepLitter(litters[i], now) end
    stepLive()
    stepLoops()
    stepBites(now)
end

Events.OnTick.Add(function()
    local ok, err = pcall(update)
    if not ok and _errors < 5 then
        _errors = _errors + 1
        print(LOG .. "ERROR " .. tostring(err))
    end
end)

Events.OnGameStart.Add(function()
    local missing = 0
    for i = 1, #NAMES do
        if not GameSounds.isKnownSound(PRE .. NAMES[i]) then
            missing = missing + 1
            print(LOG .. "ERROR sound not registered name=" .. PRE .. NAMES[i])
        end
    end
    print(LOG .. "ready sounds=" .. #NAMES .. " missing=" .. missing)
end)
