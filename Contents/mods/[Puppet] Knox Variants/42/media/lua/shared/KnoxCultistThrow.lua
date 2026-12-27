--- KnoxCultistThrow -- 컬티스트의 쥐에 맞은 플레이어가 날아가는 계획 (서버·클라 공용, B42)
---
--- 랫 스파우트(kind = "spout") : 쥐 물줄기에 떠올라 드릴처럼 돌며 3칸 날아간다. 눕기/엎드리기는 서버가 무작위로 고른다.
--- 랫스웜(kind = "swept")      : 파도 앞머리에 치여 넘어지고, 물마루에 실려 가다 던져져 컬티스트에게서 11칸 자리에 멈춘다.
--- 즉발 스웜(kind = "snap")    : 같은 동작으로 넘어지되 맞은 자리에서 3칸만 밀린다 (KnoxCultist.SNAP_PUSH). 파도(1.2배속)는 몸을 지나쳐 간다.
---                               보고 있던 쪽으로 넘어지는 방향을 정한다 (마주 보면 등으로, 등 돌리고 있으면 배로).
---
--- 맞은 사람의 클라는 막히는 거리(lim)를 스스로 재서 바로 날아가고, 다른 클라는 서버 방송을 받아 시작한다. 모든 클라가 같은 식으로 위치를 옮긴다.
---   넘어지는 상태(BumpedState)의 원격 플레이어는 엔진이 위치 동기화를 건너뛰므로(IsoPlayer.updateRemotePlayer) 각 클라가 직접 옮겨야 한다.
--- 거리는 칸, 시간은 초. 클립 뷰어의 값과 같다. 클립·셰이더를 바꾸면 같이 맞출 것.

require "KnoxCultist"
KnoxCultistThrow = KnoxCultistThrow or {}
local T = KnoxCultistThrow

T.GETUP_S = 2.4          -- 바닐라 일어나기 길이(어림). 이 동안 랫스웜·즉발 스웜에는 다시 맞지 않는다
T.REHIT_S = 0            -- 날아가는 동작이 끝난 뒤 이만큼 지나야 스파우트에 다시 맞는다. 0 = 누운 채로, 일어나는 중에도 바로 맞는다 (12-27 사용자).
                         -- 스파우트는 쿨타임이 없어 0 이면 혼자서는 못 일어나고 계속 날아갈 수 있다. T.GETUP_S 로 두면 예전처럼 다 일어난 뒤에만 맞는다

-- 스파우트: 맞은 뒤 1/60 초마다 앞으로 간 거리. 착지 0.87초, 끝 3.00칸
local SPOUT_DIST = 3.0
local SPOUT_LAND = 0.87
local SPOUT_Z = {
    Back  = { 0.000, 0.004, 0.015, 0.033, 0.058, 0.091, 0.131, 0.179, 0.233, 0.294, 0.355, 0.417, 0.478, 0.539, 0.600, 0.661, 0.723, 0.784, 0.845, 0.906, 0.968, 1.029, 1.090, 1.151, 1.213, 1.274, 1.335, 1.397, 1.458, 1.519, 1.580, 1.641, 1.703, 1.764, 1.825, 1.886, 1.948, 2.009, 2.069, 2.127, 2.181, 2.232, 2.278, 2.321, 2.362, 2.401, 2.439, 2.479, 2.520, 2.565, 2.613, 2.665, 2.720, 2.757, 2.789, 2.818, 2.845, 2.870, 2.893, 2.914, 2.932, 2.949, 2.963, 2.974, 2.984, 2.991, 2.996, 2.999, 3.000, 3.000, 3.000, 3.000, 3.000, 3.000 },
    Front = { 0.000, 0.003, 0.013, 0.030, 0.054, 0.085, 0.122, 0.166, 0.217, 0.273, 0.330, 0.387, 0.444, 0.501, 0.557, 0.614, 0.671, 0.728, 0.785, 0.842, 0.899, 0.956, 1.012, 1.069, 1.126, 1.183, 1.240, 1.297, 1.354, 1.410, 1.467, 1.524, 1.581, 1.638, 1.695, 1.752, 1.809, 1.866, 1.922, 1.979, 2.036, 2.093, 2.150, 2.207, 2.263, 2.320, 2.377, 2.434, 2.491, 2.548, 2.604, 2.661, 2.718, 2.757, 2.788, 2.818, 2.845, 2.870, 2.893, 2.914, 2.932, 2.948, 2.962, 2.974, 2.984, 2.991, 2.996, 2.999, 3.000, 3.000, 3.000, 3.000, 3.000, 3.000 },
}

-- 랫스웜
T.SWEEP_END = 11         -- 멈추는 자리 (컬티스트에서, 칸)
local SW_THROW = 7.5     -- 여기서부터 던져진다 (쥐가 마지막으로 솟구치는 자리)
local SW_ACC = 0.07       -- 이 시간에 파도 속도가 된다 (초). 길면 파도가 몸을 지나가 끝자락에서야 쓸려 간다 (12-26: 0.35 -> 0.07)
local function accel(u) if u < SW_ACC then return u * u / (2 * SW_ACC) end return u - SW_ACC / 2 end
local function brake(u, P)                                                                 -- 떠 있는 동안 등속, 닿은 뒤 미끄러지며 멈춤
    if u < P.fly then return u end
    local v = u - P.fly
    return P.fly + v - v * v / (2 * 0.47 / P.K)
end
-- 파도 종류별 값. K = 돌진 속도 배율: 파도가 빨라진 만큼 날아가는 동작도 빨리 돌린다 (안 그러면 파도가 몸을 지나간다)
-- V = 쥐 파도의 속도 (칸/초), hit·loop·tEnd = 토막 길이, fly = 던져져 떠 있는 시간
local function waveOf(K)
    local P = { K = K, V = 7.2 * K, hit = 0.45 / K, loop = 0.6 / K, tEnd = 0.75 / K, fly = 0.28 / K }
    P.L1, P.L2 = accel(P.hit), brake(P.tEnd, P)
    return P
end
local FULL, SNAP = waveOf(KnoxCultist.DASH_SPEED), waveOf(KnoxCultist.SNAP_SPEED)

--- 랫스웜 시작 뒤 몇 초에 파도 앞머리가 along 칸 앞에 닿는지 (셰이더의 돌진 식). snap = 즉발 스웜
function T.waveTime(along, snap)
    local d = along / 1.5 - 0.24
    if d < 0 then d = 0 end
    -- bp = 쥐가 마지막 도약을 시작하는 거리 (그 뒤로는 느리다). 즉발 스웜은 6칸 중 뒤쪽 3.6칸이 그 구간이다
    local bp, slope = 5.05, 0.3
    if snap then bp, slope = KnoxCultist.SNAP_TILES / 1.5 - 0.24 - 1.35, 0.4 end
    local x
    if d < 1.234 then
        x = (math.sqrt(2.25 * 2.25 + 4 * 3.643 * d) - 2.25) / 7.286
    elseif d < bp then
        x = 0.35 + (d - 1.234) / 4.8
    else
        x = 0.35 + (bp - 1.234) / 4.8 + (d - bp) * slope
    end
    return KnoxCultist.DASH_OUT_A_S + (0.025 + x) / (snap and KnoxCultist.SNAP_SPEED or KnoxCultist.DASH_SPEED)
end

--- 막히지 않을 때 날아가는 거리. along = 맞은 자리에서 컬티스트까지 (랫스웜만 쓴다)
function T.reach(kind, along)
    if kind == "spout" then return SPOUT_DIST end
    if kind == "snap" then return KnoxCultist.SNAP_PUSH end
    return math.max(T.SWEEP_END - along, 0.5)
end

--- 계획을 만든다. side = "Back" | "Front", lim = 막히는 거리
function T.plan(kind, side, along, lim)
    local full = T.reach(kind, along)
    lim = math.max(math.min(lim, full), 0)
    if kind == "spout" then
        return { kind = kind, side = side, lim = lim, total = (#SPOUT_Z[side] - 1) / 60, land = SPOUT_LAND }
    end
    local P = kind == "snap" and SNAP or FULL
    -- 즉발 스웜은 실려 가는 구간이 없다: 넘어지며 밀리고 바로 미끄러져 멈춘다
    local cr = kind == "snap" and -1 or (SW_THROW - along) / P.V - P.L1
    local v, k = P.V, 1
    if cr < 0 then
        cr = 0
        v = math.min(P.V, full / (P.L1 + 0.5 * P.L2))   -- 끝 가까이에서 맞아도 처음엔 파도와 비슷한 속도로 밀린다
        k = (full - v * P.L1) / (v * P.L2)
    else
        k = (full - P.V * (P.L1 + cr)) / (P.V * P.L2)
    end
    if lim < full - 0.01 then cr = math.max(math.min(cr, lim / P.V - P.L1 - P.L2), 0) end   -- 막히면 실려 가는 시간을 줄인다
    local loops = math.floor(cr / P.loop + 0.5)
    if loops < 1 and cr > 0.2 / P.K then loops = 1 end
    return { kind = kind, side = side, lim = lim, cr = cr, v = v, k = k, loops = loops,
        total = P.hit + cr + P.tEnd, land = P.hit + cr + P.fly }
end

--- 맞은 뒤 s 초의 상태. 반환: 앞으로 간 거리(칸), 클립 이름("SpoutedBack" 등), 재생 위치(0~1)
function T.at(pl, s)
    if s < 0 then s = 0 end
    local side = pl.side
    if pl.kind == "spout" then
        local z = SPOUT_Z[side]
        local f = s * 60
        local i = math.floor(f)
        local d
        if i >= #z - 1 then d = z[#z] else d = z[i + 1] + (z[i + 2] - z[i + 1]) * (f - i) end
        return math.min(d, pl.lim), "Spouted" .. side, math.min(s / pl.total, 1)
    end
    local P = pl.kind == "snap" and SNAP or FULL
    local d, clip, p
    if s < P.hit then
        d, clip, p = pl.v * accel(s), "SweptHit" .. side, s / P.hit
    elseif s < P.hit + pl.cr then
        local u = s - P.hit
        d, clip = pl.v * (P.L1 + u), "SweptLoop" .. side
        local q = u / pl.cr * pl.loops
        p = q - math.floor(q)
    else
        local u = math.min(s - P.hit - pl.cr, P.tEnd)
        d, clip, p = pl.v * (P.L1 + pl.cr + pl.k * brake(u, P)), "SweptEnd" .. side, u / P.tEnd
        return math.min(d, pl.lim), clip, p
    end
    -- 마지막 클립이 아니면 끝(1)에 닿지 않게 한다: 넘어짐(knockeddown) 상태는 클립이 끝나면 바로 일어난다
    return math.min(d, pl.lim), clip, math.min(p, 0.985)
end

T.CLIPS = { "SpoutedBack", "SpoutedFront", "SweptHitBack", "SweptHitFront", "SweptLoopBack", "SweptLoopFront", "SweptEndBack", "SweptEndFront" }

-- 한 칸 옮겨 갈 수 있는지: 바닥이 있고, 물이 아니고, 벽·문·창문·울타리·가구·차량에 안 막힌다
local function canStep(a, b)
    if not a or not b then return false end
    if not b:TreatAsSolidFloor() or not b:isFree(false) or b:isVehicleIntersecting() then return false end
    if b:getProperties():has(IsoFlagType.water) and not b:hasFloorOverWater() then return false end
    return not (a:isBlockedTo(b) or a:isWindowTo(b) or a:isHoppableTo(b))
end

--- (x, y, z) 에서 (dx, dy) 로 dist 칸 가는 동안 막히는 거리. 안 막히면 dist. 반환: 거리, 막은 칸 좌표(로그용) 또는 nil
function T.limit(x, y, z, dx, dy, dist)
    local cell = getCell()
    z = math.floor(z)
    local cx, cy = math.floor(x), math.floor(y)
    local cur = cell:getGridSquare(cx, cy, z)
    local s = 0
    while s < dist do
        s = math.min(s + 0.1, dist)
        local nx, ny = math.floor(x + dx * s), math.floor(y + dy * s)
        if nx ~= cx or ny ~= cy then
            local to = cell:getGridSquare(nx, ny, z)
            local ok
            if nx ~= cx and ny ~= cy then
                local a, b = cell:getGridSquare(nx, cy, z), cell:getGridSquare(cx, ny, z)
                ok = (canStep(cur, a) and canStep(a, to)) or (canStep(cur, b) and canStep(b, to))
            else
                ok = canStep(cur, to)
            end
            if not ok then return math.max(s - 0.4, 0), nx .. "," .. ny end
            cur, cx, cy = to, nx, ny
        end
    end
    return dist, nil
end
