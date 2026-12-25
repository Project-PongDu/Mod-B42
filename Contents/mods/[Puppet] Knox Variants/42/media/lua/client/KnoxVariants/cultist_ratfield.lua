-- 컬티스트 쥐 장판 (B42, 클라 전용 화면 연출). 실제 동물 개체가 아니다.
--
-- 쥐 300마리가 든 정적 메시 하나(아이템 Base.KnoxCultistRatField)를 Render3DItem 으로 매 프레임 한 번 그린다.
-- 쥐를 움직이는 건 전용 셰이더 media/shaders/knox_ratfield_static.vert 이고, 여기서는 아이템 색 값으로 시간과 방향만 넘긴다:
--   빨강 = -T      T = 기도 반복(PrayLoop) 시작 뒤 초. 0.26~1.96초에 쥐가 한 마리씩 풀려 나선으로 퍼지고, 그 뒤 컬티스트 둘레를 돈다
--   초록 = -S      S = 랫스웜 시작 뒤 초. 0~1.5초 회수(달려와 뛰어오름), 2.03~2.70초에 손끝에서 나와 10칸 돌진하고 끝에서 솟구쳤다 땅속으로 박힌다(4.4초까지). 아니면 1
--                  배니시는 S 에 더하는 수로 구분한다: 100 + 콜랩스 시작 뒤 초 / 200 + 라이즈 시작 뒤 초
--                  랫 스파우트는 300 + 시작 뒤 초. 이때 빨강 = -밀어낼 거리(모델 길이 단위), 파랑 = 미는 방향. 장판과 따로 그린다
--                  즉발 스웜은 400 + S. 쥐 300마리 중 50마리만 보인다 (6번째마다 하나)
--                  너바나는 500 + 터진 뒤 초. 죽은 쥐 290마리가 튀어나와 3칸 안에 떨어진다. 600 + n 은 앞의 n 마리를 숨긴 것(실제 시체로 바뀐 수), 550 부터는 땅속으로 꺼짐
--                  이때 빨강·파랑 = -(열여섯 방향의 닿는 거리. 방향마다 3비트, 7 = 끝까지). 벽 너머로는 안 떨어진다
--                  라이즈부터는 T = 1000 + 라이즈 시작 뒤 초로 넘기고 그 뒤로도 계속 흘린다 (쥐탑에서 뛰어내린 각에 궤도를 맞춘다)
--   파랑 = 방향/pi  랫스웜에서 컬티스트가 보는 방향. 모델 좌표 (x, z) = 타일 (x, -y) / 1.5
-- 색 값은 엔진이 1 보다 큰 값만 자르므로(ImmutableColor) 음수로 넘긴다.
--
--   F.onPlay(z, seq, opts)  : cultist.lua M.play 가 동작 클립을 시작할 때 부른다
--        release = 쥐 풀기 / swarm = 파도만 돌진 (장판은 그대로) / recall = 회수하고 장판을 끈다 / swarmOnly = 즉발 스웜: 쥐 50마리를 바로 돌진시킨다
--        vanish = 쥐가 눕는 몸을 덮고 같이 땅속으로 사라진 뒤, 목적지(opts.dest, 없으면 제자리)에서 쥐탑을 쌓았다가 흩어져 다시 장판이 된다
--   F.setDest(z, dest)      : 배니시 목적지를 고친다 / F.has(z) : 이 클라에 장판이 깔려 있는지 (회수가 시작되면 false)
--   F.keep(z)               : 장판이 켜져 있다는 서버 알림. 이 클라에 없으면(나중에 다가온 경우) 이미 도는 상태로 만든다
--   F.spout(args)           : (x, y, z) 발밑에서 쥐 80마리가 솟아 (dx, dy) 쪽으로 넘어간다. 장판이 없어도 된다
--   F.nirvana(x, y, h, lim0, lim1) : 너바나. 쥐 시체가 날아가 떨어지는 모습. 서버가 만든 실제 시체가 나타나는 만큼 지워진다
--   F.stop(z)               : 그 컬티스트의 장판을 끈다
--   우클릭 메뉴 "[KV Test] Rat field" : 컬티스트 없이 내 발밑에 장판만 띄워 본다 (디버그 모드 또는 디버그 메뉴 권한)
require "KnoxClock"
require "KnoxCultist"
require "KnoxPlagueRat"
require "KnoxCultistThrow"
KnoxCultistRatField = KnoxCultistRatField or {}
local F   = KnoxCultistRatField
local C   = KnoxCultist
local THROW = KnoxCultistThrow
local LOG = "[KnoxVariants][RatField] "

local ITEM_TYPE   = "Base.KnoxCultistRatField"
local SWARM_END_S = 4.0      -- 파도의 마지막 쥐가 땅속으로 사라지는 때는 약 3.6초
local RECALL_END_S = 1.55    -- 회수만 할 때: 마지막 쥐가 1.47초에 코트 속으로 들어간 뒤 장판을 지운다 (2.03초부터는 돌진이라 그 전에 꺼야 한다)
local WAVE_S_MIN  = 1.48     -- 그 전까지 파도 쥐는 전부 코트 속이라 그리지 않는다
local RISE_END_S  = 4.0      -- 라이즈: 3.5초면 전부 제 궤도에 든다. 그 뒤로는 보통 장판
local RISE_T0     = 1000     -- 라이즈로 깔린 장판의 T 시작값 (셰이더가 900 보다 크면 라이즈 장판으로 본다)
local FIRST_T_MAX = 800      -- 첫 장판의 T 는 이 값에 닿으면 60 으로 되감는다 (900 부터는 셰이더가 라이즈 장판으로 본다)
local KEEP_S      = 15       -- 서버의 장판 알림(4초마다)이 이만큼 끊기면 끈다. 시험용 장판(z 없음)은 제외
local LOST_MS     = 3000     -- 칸을 이만큼 못 얻으면 언로드로 본다 (순간이동 직후 잠깐 비는 것은 봐준다)

local _fields = {}   -- [키] = { z = 좀비 | nil, x, y, h, t0, s0, ang }
local SPOUT_END_S = 2.0      -- 마지막 쥐가 땅속으로 사라지는 때는 약 1.8초
local SPOUT_PUSH  = 2.0      -- 밀어낼 거리 3칸 / 1.5. 셰이더 geyAx 의 LAND 와 짝이다
local _waves = {}    -- 배열: { z, zid, x, y, h, s0, ang, dx, dy, few, hit }  랫스웜 파도. 장판과 따로 그린다
local _spouts = {}   -- 배열: { x, y, h, t0, ang }
local LITTER_R    = 3        -- 흩뿌려지는 반경(칸). KnoxPlagueRat.CORPSE_R 과 같다
local LITTER_STILL_S = 3     -- 이때면 전부 땅에 멈춰 있다
local LITTER_COUNT_MS = 100  -- 실제 시체가 몇 구 생겼는지 세는 간격
local LITTER_TIMEOUT_MS = 20000   -- 실제 시체가 다 안 와도(치워졌거나 서버 오류) 이때 그림을 지운다
local _litters = {}  -- 배열: { x, y, h, t0, lim0, lim1, base, real, nextCount }
local _item = nil
local _itemFailed = false
local _warned3d = false

local function keyOf(z)
    if isClient() then return "z" .. tostring(z:getOnlineID()) end
    return z
end

local function getItem()
    if _item or _itemFailed then return _item end
    _item = instanceItem(ITEM_TYPE)
    if not _item then
        _itemFailed = true
        print(LOG .. "ERROR item not found type=" .. ITEM_TYPE)
    else
        print(LOG .. "item ready type=" .. ITEM_TYPE .. " worldStaticModel=" .. tostring(_item:getWorldStaticItem()))
    end
    return _item
end

-- 타일 방향 (dx, dy) -> 셰이더에 넘길 각 (모델 좌표는 y 가 뒤집힌다)
local function angleOf(dx, dy)
    return math.atan2(-dy, dx)
end

local function drop(k, why)
    local f = _fields[k]
    if not f then return end
    _fields[k] = nil
    print(LOG .. "field off why=" .. tostring(why) .. " zid=" .. tostring(f.zid))
end

--- 장판을 켠다. delayMs 뒤에 쥐가 풀리기 시작한다(기도 반복이 시작하는 때). delayMs 가 음수면 이미 다 풀려 도는 상태로 시작
function F.release(k, z, x, y, h, delayMs)
    _fields[k] = { z = z, zid = z and z:getOnlineID() or -1, x = x, y = y, h = h,
        t0 = KnoxClock.now() + delayMs, s0 = nil, ang = 0, kept = KnoxClock.now(), seen = KnoxClock.now() }
    print(LOG .. "field on zid=" .. tostring(_fields[k].zid) .. string.format(" x=%.2f y=%.2f z=%.2f delayMs=%d", x, y, h, delayMs))
end

--- 이 컬티스트의 파도 방향을 고친다. (x, y) 를 주면 쥐가 나오는 자리까지 정해 고정한다 (소유 클라가 정한 값)
function F.aim(z, dx, dy, x, y)
    for i = #_waves, 1, -1 do
        local w = _waves[i]
        if w.z == z then
            if w.pinned then return end
            w.dx, w.dy, w.ang = dx, dy, angleOf(dx, dy)
            if x then w.x, w.y, w.pinned = x, y, true end
            return
        end
    end
end

--- 쥐가 아직 안 나간 파도를 없앤다 (맞아서 스킬이 끊겼을 때)
function F.cancelWave(z)
    for i = #_waves, 1, -1 do
        local w = _waves[i]
        if w.z == z and (KnoxClock.now() - w.s0) / 1000 < C.DASH_OUT_A_S then
            table.remove(_waves, i)
            print(LOG .. "wave cancelled zid=" .. tostring(w.zid))
        end
    end
end

--- 도는 쥐를 코트 속으로 거두고 장판을 끈다
function F.recall(k)
    local f = _fields[k]
    if not f then return end
    f.s0 = KnoxClock.now()
    f.rise0 = nil
    print(LOG .. "recall zid=" .. tostring(f.zid))
end

--- 랫스웜 파도: 코트에서 나온 쥐가 (dx, dy) 방향으로 돌진한다. 장판이 있으면 그대로 돈다. snap = 즉발(50마리, 준비 동작 없음)
function F.wave(z, x, y, h, dx, dy, snap)
    local w = { z = z, zid = z and z:getOnlineID() or -1, x = x, y = y, h = h, ang = angleOf(dx, dy), dx = dx, dy = dy, few = snap, hit = {},
        s0 = KnoxClock.now() - (snap and C.SNAP_SKIP_S * 1000 or 0) }
    _waves[#_waves + 1] = w
    print(LOG .. "wave zid=" .. tostring(w.zid) .. string.format(" dx=%.2f dy=%.2f", dx, dy) .. " snap=" .. tostring(snap == true))
end

--- 라이즈: 장판이 없어도 된다. 새로 쥐탑부터 쌓는다
function F.rise(k, z, x, y, h, dx, dy)
    local now = KnoxClock.now()
    _fields[k] = { z = z, zid = z and z:getOnlineID() or -1, x = x, y = y, h = h,
        t0 = now - RISE_T0 * 1000, rise0 = now, ang = angleOf(dx, dy), dx = dx, dy = dy, kept = now, seen = now, fixed = true }
    print(LOG .. "rise zid=" .. tostring(_fields[k].zid) .. string.format(" x=%.2f y=%.2f z=%.2f dx=%.2f dy=%.2f", x, y, h, dx, dy))
end

--- 콜랩스: 도는 쥐가 눕는 몸을 덮고 같이 잠긴다. 끝나면 dest(없으면 제자리)에서 라이즈
function F.collapse(k, dx, dy, dest)
    local f = _fields[k]
    if not f then return false end
    f.s0 = nil
    f.col0 = KnoxClock.now()
    f.ang = angleOf(dx, dy)
    f.dx, f.dy = dx, dy
    f.dest = dest
    f.fixed = true
    print(LOG .. "collapse zid=" .. tostring(f.zid) .. string.format(" dx=%.2f dy=%.2f", dx, dy) .. " dest=" .. tostring(dest and dest.x2) .. "," .. tostring(dest and dest.y2))
    return true
end

function F.spout(a)
    local x, y, h, dx, dy = tonumber(a.x), tonumber(a.y), tonumber(a.z), tonumber(a.dx), tonumber(a.dy)
    _spouts[#_spouts + 1] = { x = x, y = y, h = h, t0 = KnoxClock.now(), ang = angleOf(dx, dy),
        zid = tonumber(a.zid), zobj = a.zobj, dx = dx, dy = dy }
    print(LOG .. string.format("spout x=%.2f y=%.2f z=%d dx=%.2f dy=%.2f", x, y, h, dx, dy))
end

-- 이 자리 둘레에 있는 역병생쥐 시체 수
local function countCorpses(e)
    local cell, n = getCell(), 0
    local x, y = math.floor(e.x), math.floor(e.y)
    for ix = x - LITTER_R, x + LITTER_R do
        for iy = y - LITTER_R, y + LITTER_R do
            local sq = cell:getGridSquare(ix, iy, e.h)
            if sq then
                local list = sq:getDeadBodys()
                for i = 0, list:size() - 1 do
                    if list:get(i):getAnimalType() == KnoxPlagueRat.TYPE then n = n + 1 end
                end
            end
        end
    end
    return n
end

function F.nirvana(x, y, h, lim0, lim1)
    local now = KnoxClock.now()
    local e = { x = x, y = y, h = math.floor(h), lim0 = lim0, lim1 = lim1, t0 = now, real = 0, nextCount = now + 1000 }
    e.base = countCorpses(e)
    _litters[#_litters + 1] = e
    print(LOG .. string.format("nirvana litter x=%.2f y=%.2f z=%d corpsesBefore=%d", x, y, e.h, e.base))
end

function F.stop(z)
    drop(keyOf(z), "stop")
end

function F.has(z)
    local f = _fields[keyOf(z)]
    return f ~= nil and f.s0 == nil
end

function F.setDest(z, dest)
    local f = _fields[keyOf(z)]
    if f and f.col0 then f.dest = dest end
end

function F.keep(z)
    local k = keyOf(z)
    local f = _fields[k]
    if f then
        f.kept = KnoxClock.now()
    else
        F.release(k, z, z:getX(), z:getY(), z:getZ(), -60000)
    end
end

function F.onPlay(z, seq, opts)
    local k = keyOf(z)
    if seq == "release" then
        F.release(k, z, z:getX(), z:getY(), z:getZ(), C.CLIP_MS.PrayStart)
    elseif seq == "recall" then
        F.recall(k)
    elseif seq == "swarm" or seq == "swarmOnly" then
        local dx, dy = opts and tonumber(opts.dx), opts and tonumber(opts.dy)
        if not dx or not dy then
            local v = z:getForwardDirection()
            dx, dy = v:getX(), v:getY()
        end
        F.wave(z, z:getX(), z:getY(), z:getZ(), dx, dy, seq == "swarmOnly")
    elseif seq == "death" then
        -- 너바나: 깔려 있던 장판은 몸속으로 빨려 들어간다. 돌진·라이즈 중이면 그대로 끝나게 둔다
        local f = _fields[k]
        if f and not f.s0 and not f.col0 and not f.rise0 then
            F.recall(k)
        end
    elseif seq == "vanish" then
        if not _fields[k] then F.release(k, z, z:getX(), z:getY(), z:getZ(), -60000) end
        F.collapse(k, opts.dx, opts.dy, opts.dest)
    end
end

local function renderLitters(now)
    if #_litters == 0 then return end
    local item = getCore():isOption3DGroundItem() and getItem()
    local keep = {}
    for i = 1, #_litters do
        local e = _litters[i]
        local el = now - e.t0
        if now >= e.nextCount then
            e.nextCount = now + LITTER_COUNT_MS
            e.real = math.max(e.real, countCorpses(e) - e.base)
        end
        local S = 500 + math.min(el / 1000, LITTER_STILL_S)
        if el > LITTER_TIMEOUT_MS then S = 550 + (el - LITTER_TIMEOUT_MS) / 1000 elseif e.real > 0 then S = 600 + e.real end
        if e.real >= KnoxPlagueRat.CORPSES or el > LITTER_TIMEOUT_MS + 1000 then
            print(LOG .. "nirvana litter done realCorpses=" .. e.real .. string.format(" after=%.1fs", el / 1000))
        else
            keep[#keep + 1] = e
            local sq = getCell():getGridSquare(math.floor(e.x), math.floor(e.y), e.h)
            if item and sq then
                item:setColorRed(-e.lim0)
                item:setColorGreen(-S)
                item:setColorBlue(-e.lim1)
                Render3DItem(item, sq, e.x, e.y, e.h, 0)
            end
        end
    end
    _litters = keep
end

-- 쥐기둥: 장판과 같은 메시를 솟는 자리에 한 번 더 그린다
local function renderSpouts(now)
    if #_spouts == 0 then return end
    local item = getCore():isOption3DGroundItem() and getItem()
    local keep = {}
    for i = 1, #_spouts do
        local e = _spouts[i]
        local g = (now - e.t0) / 1000
        if g < SPOUT_END_S then
            keep[#keep + 1] = e
            local sq = getCell():getGridSquare(math.floor(e.x), math.floor(e.y), e.h)
            if item and sq then
                item:setColorRed(-SPOUT_PUSH)
                item:setColorGreen(-(300 + g))
                item:setColorBlue(e.ang / math.pi)
                Render3DItem(item, sq, e.x, e.y, e.h, 0)
            end
        end
    end
    _spouts = keep
end

local function renderWaves(now)
    if #_waves == 0 then return end
    local item = getCore():isOption3DGroundItem() and getItem()
    local keep = {}
    for i = 1, #_waves do
        local w = _waves[i]
        local z, S = w.z, (now - w.s0) / 1000
        if S <= SWARM_END_S and not (z and z:isDead()) then
            keep[#keep + 1] = w
            -- 돌진이 시작된 뒤에는 컬티스트가 걸어가도 파도가 따라 밀리지 않게 자리를 고정한다
            if z and not w.pinned and S < C.DASH_OUT_A_S and z:getCurrentSquare() then w.x, w.y, w.h = z:getX(), z:getY(), z:getZ() end
            local sq = getCell():getGridSquare(math.floor(w.x), math.floor(w.y), math.floor(w.h))
            if item and sq and S >= WAVE_S_MIN then
                item:setColorRed(-60)   -- T: 다 풀린 장판과 같은 값
                item:setColorGreen(-(w.few and 400 + S or S))
                item:setColorBlue(w.ang / math.pi)
                Render3DItem(item, sq, w.x, w.y, w.h, 0)
            end
        else
            print(LOG .. "wave end zid=" .. tostring(w.zid))
        end
    end
    _waves = keep
end

local function render()
    local now = KnoxClock.now()
    renderWaves(now)
    renderSpouts(now)
    renderLitters(now)
    -- 콜랩스가 끝난 장판: 목적지에서 라이즈로 잇는다 (도는 표를 고치므로 그리기 전에 따로 한다)
    local ended = nil
    for k, f in pairs(_fields) do
        if f.col0 and now - f.col0 >= C.CLIP_MS.VanishCollapse then
            ended = ended or {}
            ended[#ended + 1] = k
        end
    end
    if ended then
        for i = 1, #ended do
            local f = _fields[ended[i]]
            local d = f.dest
            if d then
                F.rise(ended[i], f.z, tonumber(d.x2), tonumber(d.y2), tonumber(d.z2), tonumber(d.dx2), tonumber(d.dy2))
            else
                F.rise(ended[i], f.z, f.x, f.y, f.h, f.dx, f.dy)
            end
        end
    end
    local dead = nil
    for k, f in pairs(_fields) do
        local gone = nil
        local z = f.z
        if z then
            if z:isDead() then
                gone = "cultist dead"
            elseif not z:getCurrentSquare() then
                if now - f.seen > LOST_MS then gone = "cultist unloaded" end
            else
                f.seen = now
                -- 배니시 동안은 정해진 자리에 그린다 (다른 클라에서는 좀비 좌표가 늦게 옮겨진다)
                if not f.fixed then f.x, f.y, f.h = z:getX(), z:getY(), z:getZ() end
            end
        end
        local T = (now - f.t0) / 1000
        if T >= FIRST_T_MAX and T < RISE_T0 then
            f.t0 = now - 60000
            T = 60
        end
        local S = -1
        if f.col0 then
            S = 100 + (now - f.col0) / 1000
        elseif f.rise0 then
            local r = (now - f.rise0) / 1000
            if r < RISE_END_S then
                S = 200 + r
            else
                f.rise0 = nil
                f.fixed = false
                print(LOG .. "rise done, field circling zid=" .. tostring(f.zid))
            end
        end
        if f.s0 then
            S = (now - f.s0) / 1000
            if S > RECALL_END_S then gone = "recalled" end
        end
        if f.col0 or f.rise0 or f.s0 then f.kept = now end
        if not gone and z and (now - f.kept) / 1000 > KEEP_S then gone = "no word from server" end
        if gone then
            dead = dead or {}
            dead[#dead + 1] = { k, gone }   -- 도는 표에서 바로 지우지 않는다
        else
            local item = getItem()
            local sq = getCell():getGridSquare(math.floor(f.x), math.floor(f.y), math.floor(f.h))
            if item and sq then
                if not getCore():isOption3DGroundItem() then
                    if not _warned3d then
                        _warned3d = true
                        print(LOG .. "skipped: display option '3D ground items' is off")
                    end
                else
                    item:setColorRed(-T)
                    item:setColorGreen(-S)
                    item:setColorBlue(f.ang / math.pi)
                    Render3DItem(item, sq, f.x, f.y, f.h, 0)
                    if not f.drawn then
                        f.drawn = true
                        print(LOG .. "first draw zid=" .. tostring(f.zid) .. string.format(" T=%.2f S=%.2f", T, S))
                    end
                end
            end
        end
    end
    if dead then
        for i = 1, #dead do drop(dead[i][1], dead[i][2]) end
    end
end
Events.RenderOpaqueObjectsInWorld.Add(render)

-- ───────── 명중 판정 (이 클라의 플레이어만) ─────────
-- 화면에 보이는 쥐와 내 실제 위치로 정한다. 맞았으면 바로 날아가면서 서버에 알리고, 서버가 확인해 물림 피해를 넣고 남들에게 Throw 를 방송한다. 시험용 장판(컬티스트 없음)은 판정하지 않는다

local function report(p, kind, zid, zobj, dx, dy, along, front)
    local a = { zid = zid, kind = kind, x = p:getX(), y = p:getY(), dx = dx, dy = dy, along = along, side = front and "Front" or "Back" }
    print(LOG .. "hit by " .. kind .. " zid=" .. tostring(zid) .. " player=" .. tostring(p:getUsername())
        .. string.format(" at=%.2f,%.2f along=%.2f", a.x, a.y, along))
    if isClient() then
        a.lim = THROW.startOwn(p, kind, front, dx, dy, along)   -- 서버 답을 기다리면 그만큼 늦게 쓸려 간다
        sendClientCommand(p, C.NET, "Hit", a)
    elseif KnoxCultistServer then
        a.zobj = zobj
        KnoxCultistServer.hit(p, a)
    end
end

local function canHit(p, h)
    return C.validPlayer(p) and math.floor(p:getZ()) == math.floor(h) and p:getVehicle() == nil and not THROW.active(p)
end

local function judgeSpout(e, p, now)
    if now - e.t0 < C.SPOUT_HIT_MS - C.SPOUT_AIM_MS then return false end
    local x, y = p:getX() - e.x, p:getY() - e.y
    local d = math.sqrt(x * x + y * y)
    if canHit(p, e.h) then
        if d <= C.SPOUT_RADIUS then
            report(p, "spout", e.zid, e.zobj, e.dx, e.dy, 0, ZombRand(2) == 1)
        elseif d <= C.SPOUT_AIM_MAX then
            print(LOG .. string.format("spout dodged player=%s dist=%.2f", tostring(p:getUsername()), d))
        end
    end
    return true
end

local function judgeDash(f, p, now)
    local s = (now - f.s0) / 1000
    if s < C.DASH_OUT_A_S or s > C.DASH_END_S or not canHit(p, f.h) then return end
    local px, py = p:getX() - f.x, p:getY() - f.y
    local along = px * f.dx + py * f.dy
    local side = math.abs(px * f.dy - py * f.dx)
    if along <= 0 or along > C.DASH_TILES or s < THROW.waveTime(along) then return end
    if along < C.dashReach(s - C.DASH_OUT_B_S) - 0.4 then return end
    if side > C.DASH_HALF_W + math.tan(math.rad(C.DASH_FAN_DEG)) * along then return end
    if not C.lineOpen(f.x, f.y, f.h, p:getX(), p:getY(), p:getZ()) then return end
    local r = math.max(math.sqrt(px * px + py * py), 0.01)
    local ux, uy = px / r, py / r
    local v = p:getForwardDirection()
    f.hit[p] = true
    -- 등 돌리고 있으면(가는 쪽을 보고 있으면) 엎어지고, 마주 보고 있으면 뒤로 넘어간다
    report(p, "swept", f.zid, f.z, ux, uy, r, v:getX() * ux + v:getY() * uy > 0)
end

Events.OnTick.Add(function()
    if #_waves == 0 and #_spouts == 0 then return end
    local now = KnoxClock.now()
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p then
            for j = 1, #_spouts do
                local e = _spouts[j]
                if (e.zid or e.zobj) and not (e.judged and e.judged[i]) and judgeSpout(e, p, now) then
                    e.judged = e.judged or {}
                    e.judged[i] = true
                end
            end
            for j = 1, #_waves do
                local w = _waves[j]
                if w.z and not w.hit[p] then judgeDash(w, p, now) end
            end
        end
    end
end)

-- ───────── 시험 메뉴 ─────────

local TEST_KEY = "test"

local function onTestField(playerObj, mode)
    local x, y, h = playerObj:getX(), playerObj:getY(), playerObj:getZ()
    if mode == "orbit" then
        F.release(TEST_KEY, nil, x, y, h, -60000)
    elseif mode == "release" then
        F.release(TEST_KEY, nil, x, y, h, 0)
    elseif mode == "swarm" then
        local v = playerObj:getForwardDirection()
        F.wave(nil, x, y, h, v:getX(), v:getY(), false)
    elseif mode == "vanish" then
        if not _fields[TEST_KEY] then F.release(TEST_KEY, nil, x, y, h, -60000) end
        local v = playerObj:getForwardDirection()
        F.collapse(TEST_KEY, v:getX(), v:getY(), nil)
    elseif mode == "spout" then
        local v = playerObj:getForwardDirection()
        F.spout({ x = x, y = y, z = math.floor(h), dx = v:getX(), dy = v:getY() })
    elseif mode == "nirvana" then
        if isClient() then sendClientCommand(playerObj, KnoxPlagueRat.NET, "TestLitter", {}) else KnoxPlagueRatServer.litter(x, y, h, "test") end
    elseif mode == "sweep" then
        if isClient() then sendClientCommand(playerObj, KnoxPlagueRat.NET, "TestSweep", {}) else KnoxPlagueRatServer.sweep(x, y, h) end
    elseif mode == "off" then
        drop(TEST_KEY, "test off")
    end
    print(LOG .. "test mode=" .. tostring(mode))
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
    local opt = context:addOption("[KV Test] Rat field", worldobjects, nil)
    local sub = ISContextMenu:getNew(context)
    context:addSubMenu(opt, sub)
    sub:addOption("At my feet: rats circling", playerObj, onTestField, "orbit")
    sub:addOption("At my feet: release (rats pour out, then circle)", playerObj, onTestField, "release")
    sub:addOption("At my feet: rat swarm (dash where I face, field stays)", playerObj, onTestField, "swarm")
    sub:addOption("At my feet: vanish (collapse, then rat tower and rise)", playerObj, onTestField, "vanish")
    sub:addOption("At my feet: rat spout (toward where I face, no throw)", playerObj, onTestField, "spout")
    sub:addOption("At my feet: nirvana (290 real corpses, no cultist)", playerObj, onTestField, "nirvana")
    sub:addOption("Remove plague rat corpses within 10 tiles", playerObj, onTestField, "sweep")
    sub:addOption("Remove test field", playerObj, onTestField, "off")
end
Events.OnFillWorldObjectContextMenu.Add(onFillMenu)
