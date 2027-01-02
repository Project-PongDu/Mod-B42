-- 컬티스트 쥐 장판 (B42, 클라 전용 화면 연출). 실제 동물 개체가 아니다.
--
-- 쥐 300마리가 든 정적 메시 하나를 매 프레임 그린다 (타일 오브젝트 경로, 아래 참고).
-- 쥐를 움직이는 건 전용 셰이더 media/shaders/knox_ratfield_obj_static.vert 이고, 여기서는 색 값 셋으로 시간과 방향만 넘긴다:
--   빨강 = -T      T = 기도 반복(PrayLoop) 시작 뒤 초. 0.26~1.96초에 쥐가 한 마리씩 풀려 나선으로 퍼지고, 그 뒤 컬티스트 둘레를 돈다
--   초록 = -S      S = 랫스웜 시작 뒤 초. 0~1.5초 회수(달려와 뛰어오름), 2.03초부터(끝은 C.DASH_OUT_B_S, 1배속이면 2.70초) 손끝에서 나와 10칸 돌진하고 끝에서 솟구쳤다 땅속으로 박힌다(5.0초까지). 아니면 1
--                  배니시는 S 에 더하는 수로 구분한다: 100 + 콜랩스 시작 뒤 초 / 200 + 라이즈 시작 뒤 초
--                  랫 스파우트는 300 + 시작 뒤 초. 이때 빨강 = -밀어낼 거리(모델 길이 단위), 파랑 = 미는 방향. 장판과 따로 그린다
--                  즉발 스웜은 400 + S. 쥐 300마리 중 30마리만 보인다 (10번째마다 하나)
--                  너바나는 500 + 터진 뒤 초. 죽은 쥐 297마리가 튀어나와 3칸 안에 떨어진다. 600 + n 은 앞의 n 마리를 숨긴 것(실제 시체로 바뀐 수), 550 부터는 땅속으로 꺼짐
--                  이때 빨강·파랑 = -(열여섯 방향의 닿는 거리. 방향마다 3비트, 7 = 끝까지). 벽 너머로는 안 떨어진다
--                  라이즈부터는 T = 1000 + 라이즈 시작 뒤 초로 넘기고 그 뒤로도 계속 흘린다 (쥐탑에서 뛰어내린 각에 궤도를 맞춘다)
--   파랑 = 방향/pi  랫스웜에서 컬티스트가 보는 방향. 모델 좌표 (x, z) = 타일 (x, -y) / 1.5
-- 값은 음수로 넘긴다 (1 보다 큰 값은 emitObj 가 1 로 자른다. 옛 아이템 경로에서 엔진이 그렇게 잘랐고 셰이더가 거기에 맞춰져 있다).
--
-- 그리는 경로 (아이소 화면): 타일 오브젝트 경로 하나뿐이다. 월드에 넣지 않은 IsoObject 의 render 로 그린다 (IsoObjectModelDrawer).
--        이 경로는 표시 옵션 "3D 바닥 아이템"을 보지 않는다: 옵션을 켜든 끄든 같은 그림이 나온다. Lua 도 그 옵션을 읽지 않는다.
--        (2027-01-01 까지는 아이템 Base.KnoxCultistRatField 를 Render3DItem 으로 그렸다. 그 경로는 옵션이 꺼져 있으면 엔진이 모델을
--         안 그려서(WorldItemModelDrawer.renderMain) 없앴다. 판정이 있는 스킬이라 옵션에 따라 보이고 안 보이면 안 된다)
--        이 경로는 틴트가 흰색 고정이라 위의 세 값을 주변광 자리(ColorInfo)로 넘기고, 칸 밝기는 spriteModel 의 translate 에 싣는다.
--        쥐가 있을 수 없는 칸(물, 바닥 없는 칸)에는 쥐를 그리지 않는다: 그리는 자리 둘레 11 x 11 칸을 조사해 같이 넘긴다 (maskFor, emitObj).
--        랫스웜(돌진 쥐)은 거기에 더해 파도가 나온 칸에서 시선이 막힌 칸(벽·닫힌 문 뒤)에도 그리지 않는다: 맞는 판정이 닿는 칸에만 그린다 (waveMask).
--        모델·스크립트는 scripts/Knox_cultist_ratfield.txt 의 KnoxCultistRatFieldObj / KnoxCultistRatFieldTile, 셰이더는 knox_ratfield_obj. emitObj 참고
--   Viewpoint 1·3인칭은 이 경로가 아니다: 그릴 값만 모아 호환 모드(자바)에 넘긴다 (맨 아래 OnTick). 칸 가림은 거기에 없다
--
--   회전 중심 옮기기 (랫 스파우트 동안): 장판의 바깥 테두리는 그대로 두고, 쥐를 안쪽 고리로 끌어모으면서(m) 회전 중심을 쥐기둥 쪽으로 옮긴다
--        중심(x, y)과 m 은 스프링처럼 따라간다 (stepCenter). turn = 모여 있던 시간: 그만큼 더 돌려서 모여 있는 동안 빨리 달리게 한다 (셰이더 RUSH_IN 쥐기둥 옆 3배, RUSH_OUT 가장자리 1.5배)
--        보통 장판  : 파랑 = -(turn 정수부 6비트, 중심 x, y 각 9비트), 초록 = (m 8비트, turn 소수부 10비트, 중심이 멀어지는 속도 6비트, + 1) / 2^24. 초록이 1 이면 안 옮긴 것
--        회수·콜랩스: 파랑 = -(turn 윗자리 3비트, 방향 9비트, 중심 x, y 각 6비트) - 2, 초록 = -1000 - (m 3비트, turn 9비트, 콜랩스면 1, S 11비트). 셰이더가 0.6초 동안 되돌린다
--
--   걷기 치우침: 컬티스트가 걷는 동안 장판이 가는 쪽의 반대로 LAG_TILES 칸 처진다. 회전 중심은 컬티스트 자리 그대로이고 바깥 쥐일수록 뒤에 처진다 (앞이 짧고 뒤가 길다)
--        셰이더는 그대로다: 메시 전체를 처진 만큼 뒤에 그리고, 위의 회전 중심에 그 반대 값을 더해 넘긴다 (안쪽 쥐일수록 도로 끌려와 컬티스트 둘레에 남는다). 모으기와 turn 은 건드리지 않는다
--        회수·콜랩스가 시작되면 freezeCenter 가 같이 얼리고, 그리는 자리도 셰이더와 같은 0.6초 곡선(backK)으로 되돌린다
--
--   F.onPlay(z, seq, opts)  : cultist.lua M.play 가 동작 클립을 시작할 때 부른다
--        release = 쥐 풀기 / swarm = 장판의 쥐를 전부 거둔 뒤 돌진, 돌진이 다 나가면 다시 풀려 장판이 된다 (그동안에도 장판은 켜져 있는 것으로 친다) / recall = 회수하고 장판을 끈다 / swarmOnly = 즉발 스웜: 쥐 30마리를 바로 돌진시킨다
--        vanish = 쥐가 눕는 몸을 덮고 같이 땅속으로 사라진 뒤, 목적지(opts.dest, 없으면 제자리)에서 쥐탑을 쌓았다가 흩어져 다시 장판이 된다
--   F.setDest(z, dest)      : 배니시 목적지를 고친다 / F.has(z) : 이 클라에 장판이 깔려 있는지 (회수가 시작되면 false)
--   F.keep(z)               : 장판이 켜져 있다는 서버 알림. 이 클라에 없으면(나중에 다가온 경우) 이미 도는 상태로 만든다
--   F.spout(args)           : (x, y, z) 발밑에서 쥐 80마리가 솟아 (dx, dy) 쪽으로 넘어간다. 장판이 없어도 된다
--   F.nirvana(x, y, h, lim0, lim1) : 너바나. 쥐 시체가 날아가 떨어지는 모습. 서버가 만든 실제 시체가 나타나는 만큼 지워진다
--   F.stop(z)               : 그 컬티스트의 장판을 끈다
--   F.records()             : 장판·파도·쥐기둥·시체 기록 (cultist_sound.lua 가 매 틱 읽어 소리를 맞춘다)
require "KnoxClock"
require "KnoxCultist"
require "KnoxPlagueRat"
require "KnoxCultistThrow"
require "KnoxVariants/view"
KnoxCultistRatField = KnoxCultistRatField or {}
local F   = KnoxCultistRatField
local C   = KnoxCultist
local THROW = KnoxCultistThrow
local VIEW  = KnoxVariantsView
local LOG = "[KnoxVariants][RatField] "

local SWARM_END_S = C.DASH_END_S + 0.4    -- 파도의 마지막 쥐가 땅속으로 사라진 뒤(C.DASH_END_S) 파도 기록을 지우는 때
local RECALL_END_S = 1.55    -- 회수만 할 때: 마지막 쥐가 1.47초에 코트 속으로 들어간 뒤 장판을 지운다 (2.03초부터는 돌진이라 그 전에 꺼야 한다)
local SWARM_BACK_S = C.DASH_OUT_B_S + 0.03   -- 랫스웜: 마지막 돌진 쥐가 나간 뒤 (C.DASH_OUT_B_S) 새 쥐가 풀리기 시작하는 때
local SWARM_KEEP_MS = 900    -- 콜랩스가 끼어들 때만 쓴다: 거두기 시작하고 이만큼 안이면 장판을 그대로 두고, 뒤면 처음부터 다시 푼다
local WAVE_S_MIN  = 1.48     -- 그 전까지 파도 쥐는 전부 코트 속이라 그리지 않는다
local RISE_END_S  = 4.0      -- 라이즈: 3.5초면 전부 제 궤도에 든다. 그 뒤로는 보통 장판
local RISE_FREE_MS = C.CLIP_MS.VanishRise   -- 라이즈 클립이 끝나는 때. 이때부터 컬티스트가 걸을 수 있으므로 장판 고정을 푼다 (예전엔 RISE_END_S 까지 고정이라 그 사이 걸은 만큼 쥐가 한 번에 밀렸다)
local SLIP_W      = 6        -- 고정이 풀릴 때 그리던 자리와 컬티스트 자리가 다르면 그 차이를 이 빠르기(1/초)로 줄인다
local LAG_TILES   = 1.5      -- 걷는 동안 장판이 뒤로 처지는 거리 (칸, 12-27 사용자)
local LAG_FULL    = 0.8      -- 이 속도(칸/초)부터 다 처진다. 그보다 느리면 속도에 비례한다
local LAG_SMOOTH  = 0.15     -- 속도를 고르게 하는 시간 (초). 좀비 좌표는 그리는 프레임마다 바뀌지 않는다
local RISE_T0     = 1000     -- 라이즈로 깔린 장판의 T 시작값 (셰이더가 900 보다 크면 라이즈 장판으로 본다)
local FIRST_T_MAX = 800      -- 첫 장판의 T 는 이 값에 닿으면 60 으로 되감는다 (900 부터는 셰이더가 라이즈 장판으로 본다)
local KEEP_S      = 15       -- 서버의 장판 알림(4초마다)이 이만큼 끊기면 끈다. 시험용 장판(z 없음)은 제외
local LOST_MS     = 3000     -- 칸을 이만큼 못 얻으면 언로드로 본다 (순간이동 직후 잠깐 비는 것은 봐준다)

local _fields = {}   -- [키] = { z = 좀비 | nil, x, y, h, t0, s0, ang }
local SPOUT_END_S = 2.0      -- 마지막 쥐가 땅속으로 사라지는 때는 약 1.8초
local SPOUT_PUSH  = 2.0      -- 밀어낼 거리 3칸 / 1.5. 셰이더 geyAx 의 LAND 와 짝이다
local SPIN_W      = 4.0      -- 회전 중심이 따라가는 빠르기 (1/초). 약 1초에 90%
local SPIN_MAX    = 2.1      -- 중심이 컬티스트에게서 가장 멀리 가는 거리 (모델 길이, 약 3.2칸). 장판 반지름 3.15 에 가까우면 쥐가 한쪽에 몰린다
local TURN_WRAP   = 64       -- 모여 있던 시간은 이 값(초)에서 0 으로 되감는다. 셰이더 TURN_P 와 같은 값: 셰이더가 쥐마다 더 도는 빠르기를 이 주기에 맞춰 두어서 되감겨도 자리가 안 튄다
local TURN_BACK   = 0.015    -- 다시 퍼진 뒤 1초마다 이만큼씩 되돌린다. 크면 그동안 쥐가 느려 보인다
local SPIN_CAST   = 1 / 1.5  -- 쥐기둥 자리가 정해지기 전(0.3초)에는 휘두르는 쪽 1칸 앞을 향해 옮기기 시작한다
local SPIN_CAST_MS = 800     -- 자리가 이만큼 안 정해지면 스킬이 끊긴 것으로 본다
local _waves = {}    -- 배열: { z, zid, x, y, h, s0, ang, dx, dy, few, hit }  랫스웜 파도. 장판과 따로 그린다
local _spouts = {}   -- 배열: { x, y, h, t0, ang }
local LITTER_R    = 3        -- 흩뿌려지는 반경(칸). KnoxPlagueRat.CORPSE_R 과 같다
local LITTER_STILL_S = 3     -- 이때면 전부 땅에 멈춰 있다
local LITTER_COUNT_MS = 100  -- 실제 시체가 몇 구 생겼는지 세는 간격
local LITTER_TIMEOUT_MS = 20000   -- 실제 시체가 다 안 와도(치워졌거나 서버 오류) 이때 그림을 지운다
local _litters = {}  -- 배열: { x, y, h, t0, lim0, lim1, base, real, nextCount }
-- 타일 오브젝트 경로. 수치의 근거는 emitObj 위 주석
local OBJ_SPRITE_MODEL = "KnoxCultistRatFieldTile"   -- scripts/Knox_cultist_ratfield.txt 의 spriteModel 이름
local OBJ_Z = 0.00175          -- 바닥에서 띄우는 높이. 옛 아이템 경로에서 엔진이 더하던 값 (WorldItemModelDrawer.renderMain 의 adjustedZ)
local OBJ_CARPET_Z = 0.003     -- 카펫 칸이면 거기에 더 더하는 값 (같은 함수)
local OBJ_LIGHT = 0.4 + 0.7 * 0.375 * (1 - math.sqrt(29) / 5000)   -- 쥐 밝기 = 칸 밝기 x 이 값 (약 0.662). 옛 아이템 경로에서 엔진이 넣던 밝기와 같다
local _obj, _objFailed, _objTr, _objCol, _objLight, _objSm = nil, false, nil, nil, nil, nil
-- 칸 가림 (타일 오브젝트 경로). 쥐가 있을 수 없는 칸: 칸이 없다 / 바닥이 없다(허공) / 물이다
local MASK_TTL_MS = 400        -- 조사한 결과를 이만큼 다시 쓴다 (칸은 드물게 바뀐다)
local MASK_KEEP   = 32         -- 기억해 두는 격자 수. 넘으면 전부 버린다
local MASK_LOG_MS = 10000      -- 가림 로그를 남기는 최소 간격
local WAVE_MASK_TTL_MS = 150   -- 랫스웜의 칸 표를 다시 셈하는 간격. 담장이 부서져 길이 트이면(서버가 C.DASH_GNAW_MS 마다 부순다) 이 시간 안에 그 뒤 칸에도 쥐가 보인다
local WAVE_LEN, WAVE_HALF = 9.9, 2.4   -- 랫스웜 돌진 쥐가 그리는 자리에서 가는 범위(칸): 앞으로 0 ~ 9.89, 옆으로 2.35 (셰이더로 잰 값, extent.py)
local SNAP_LEN, SNAP_HALF = 5.8, 1.4   -- 즉발 스웜: 앞으로 5.79, 옆으로 1.40
local _masks, _maskN = {}, 0
local _maskLogAt, _maskLogKey = 0, nil
-- Viewpoint 1·3인칭: 그리지 않고 그릴 값만 모은다 (nil = 아이소, 평소처럼 그린다). 맨 아래 OnTick 참고
local _vpDraws = nil
local _vpLogged = false

local function keyOf(z)
    if isClient() then return "z" .. tostring(z:getOnlineID()) end
    return z
end

-- 이번 프레임에 그릴 수 있나. Viewpoint 1·3인칭이면 그릴 값만 모으므로 늘 참. 아이소면 타일 오브젝트를 못 만든 경우(스크립트 없음)만 거짓.
-- 표시 옵션 "3D 바닥 아이템"은 보지 않는다
local function canDraw()
    return _vpDraws ~= nil or not _objFailed
end

-- 타일 오브젝트 하나를 만들어 두고 그릴 때마다 render 만 부른다. 월드에는 넣지 않는다 (칸 없음: 어느 칸의 물체 목록에도 없다).
-- 스프라이트 "" 는 엔진이 늘 갖고 있는 빈 스프라이트다 (IsoSpriteManager.emptySprite, invisible): 모델이 아직 안 불러와졌을 때
-- 대신 그릴 그림이 없고, 마우스로 집히는 영역도 생기지 않는다
local function getObj(sq)
    if _obj or _objFailed then return _obj end
    local obj = IsoObject.new(getCell(), sq, getSprite(""))
    obj:setSquare(nil)
    obj:setSpriteModelName(OBJ_SPRITE_MODEL)
    local sm = obj:getSpriteModel()
    if not sm then
        _objFailed = true
        print(LOG .. "ERROR object path: sprite model script not found name=" .. OBJ_SPRITE_MODEL)
        return nil
    end
    _obj, _objTr, _objSm = obj, sm:getTranslate(), sm
    _objCol, _objLight = ColorInfo.new(1, 1, 1, 1), ColorInfo.new(1, 1, 1, 1)
    print(LOG .. "object path ready spriteModel=" .. OBJ_SPRITE_MODEL .. " modelScript=" .. tostring(sm:getModelScriptName()))
    return _obj
end

-- 쥐가 있을 수 없는 칸을 찾아 표 m 을 채운다. (gx, gy, gz) 칸을 가운데로 한 11 x 11 칸:
--   m[1..11] = 북쪽 줄부터 한 줄씩, 서쪽 칸이 1 의 자리인 11비트 수. 비트가 서 있으면 쥐가 있어도 되는 칸
--   m.blocked = 쥐가 있을 수 없는 칸 수 (0 이면 가릴 것이 없다). m.water / m.air / m.none / m.wall = 그중 물 / 바닥 없는 칸 / 불러오지 않았거나 없는 칸 / 시선이 막힌 칸
-- 물 위에 놓인 바닥(다리, 부두)은 걸어 다닐 수 있는 칸이므로 물로 치지 않는다 (엔진의 길찾기와 같은 기준: PathFindBehavior2, hasFloorOverWater)
-- ox, oy (랫스웜만 준다) = 파도가 나온 칸. 그 칸에서 쥐가 닿지 못하는 칸에는 쥐를 그리지 않는다: 그 칸에 선 사람은 맞지 않기 때문이다.
--   맞는 판정(아래 judgeDash)과 서버의 오브젝트 피해(KnoxCultistServer.lua gnawBand)가 쓰는 것과 같은 함수 C.swarmOpen 으로 같은 두 칸을 잰다.
--   [01-02] 막고 있는 것(벽·담장·철망·낮은 울타리·닫힌 문·멀쩡한 창문)은 부서져야 그 뒤가 그려진다. 건물 벽 뒤는 끝까지 안 그려진다
local function fillMask(m, gx, gy, gz, now, ox, oy)
    local cell, water, air, none, wall = getCell(), 0, 0, 0, 0
    local memo = ox and {} or nil
    for row = 1, 11 do
        local y, bits, bit = gy + row - 6, 0, 1
        for col = 1, 11 do
            local x = gx + col - 6
            local sq = cell:getGridSquare(x, y, gz)
            if not sq then
                none = none + 1
            elseif not sq:TreatAsSolidFloor() then
                air = air + 1
            elseif sq:has(IsoFlagType.water) and not sq:hasFloorOverWater() then
                water = water + 1
            elseif ox and not C.swarmOpen(ox, oy, gz, x, y, gz, memo) then
                wall = wall + 1
            else
                bits = bits + bit
            end
            bit = bit * 2
        end
        m[row] = bits
    end
    m.t, m.blocked, m.water, m.air, m.none, m.wall = now, water + air + none + wall, water, air, none, wall
    return m
end

-- 장판·쥐기둥·시체 더미의 표. 격자 가운데 칸마다 하나씩 두고 MASK_TTL_MS 동안 다시 쓴다 (시선은 보지 않는다)
local function maskFor(gx, gy, gz, now)
    local key = (gx * 131072 + gy) * 64 + gz + 32
    local m = _masks[key]
    if m and now - m.t < MASK_TTL_MS then return m end
    if not m then
        if _maskN >= MASK_KEEP then _masks, _maskN = {}, 0 end
        m = {}
        _masks[key], _maskN = m, _maskN + 1
    end
    return fillMask(m, gx, gy, gz, now)
end

-- 랫스웜의 표. 파도 기록(w.mask)에 하나씩 둔다: 시선을 파도가 나온 칸에서 재므로 파도마다 다르다
local function waveMask(w, gx, gy, gz, now)
    local ox, oy = math.floor(w.x), math.floor(w.y)
    local m = w.mask
    if m and now - m.t < WAVE_MASK_TTL_MS and m.gx == gx and m.gy == gy and m.gz == gz and m.ox == ox and m.oy == oy then return m end
    if not m then
        m = {}
        w.mask = m
    end
    m.gx, m.gy, m.gz, m.ox, m.oy = gx, gy, gz, ox, oy
    return fillMask(m, gx, gy, gz, now, ox, oy)
end

-- 세 점의 한 축 좌표를 덮는 격자의 가운데 칸. a = 그리는 자리, b·c = 돌진이 끝나는 양쪽 귀퉁이. 격자는 가운데 칸과 그 양옆 5칸씩(11칸)이다
-- 세 점이 10칸 넘게 벌어져 다 못 덮으면 돌진이 끝나는 쪽에 맞춘다 (그리는 자리 쪽은 컬티스트가 서 있는 땅이라 가릴 일이 드물다)
local function gridAxis(a, b, c)
    local lo, hi = math.min(a, math.min(b, c)), math.max(a, math.max(b, c))
    if hi - lo <= 10 then return math.floor((lo + hi) / 2) end
    if a == lo then return math.floor(hi) - 5 end
    return math.floor(lo) + 5
end

-- 랫스웜의 돌진 쥐는 그리는 자리에서 보는 쪽으로 10칸(즉발은 6칸)을 달려 나간다: 가림 격자를 그 길의 한가운데로 옮긴다
local function waveGrid(w)
    local fx, fy = math.cos(w.ang), -math.sin(w.ang)
    local len, half = WAVE_LEN, WAVE_HALF
    if w.few then len, half = SNAP_LEN, SNAP_HALF end
    local ex, ey = w.x + fx * len, w.y + fy * len
    return gridAxis(w.x, ex - fy * half, ex + fy * half), gridAxis(w.y, ey + fx * half, ey - fx * half)
end

-- 타일 오브젝트 경로로 한 번 그린다. 옛 아이템 경로(Render3DItem, 2027-01-01 에 없앰)와 화면에 같게 나오도록 맞춘 것들 (엔진 소스 42.23):
--   자리   : IsoObject.render 가 받은 x, y 에 0.5 를 더해 그리므로 0.5 를 빼서 넘긴다. 높이에는 옛 아이템 경로가 더하던 OBJ_Z(카펫이면 OBJ_CARPET_Z 더)를 더한다
--   방향   : 이 경로의 카메라가 Y 축으로 180도 더 돌아가 있다 -> 셰이더(knox_ratfield_obj_static.vert)가 x, z 를 뒤집어 되돌린다
--   셰이더 값: 옛 아이템 경로는 아이템 색(틴트)으로 갔고 1 보다 큰 값은 엔진이 1 로 잘랐다 (ImmutableColor). 여기서는 ColorInfo 가 주변광 자리로
--            그대로 가므로 같은 값이 되게 직접 자른다. 이 경로의 틴트는 흰색 고정이다
--   밝기   : 옛 아이템 경로는 엔진이 칸 밝기를 넣었다 (주변광 x 0.4 + 4번 조명 x 0.7 = 칸 밝기 x OBJ_LIGHT, 1 에서 자름). 주변광 자리를 셰이더 값이
--            쓰므로 같은 밝기를 여기서 계산해 spriteModel 의 translate 에 싣는다. 엔진이 변환 행렬의 이동 칸에 (-x / 1.5, y / 1.5, z / 1.5) 로 넣고
--            셰이더가 그 칸을 위치에 더하지 않고 밝기로 읽는다. 엔진은 render 호출 안에서 행렬을 복사해 두므로
--            (IsoObjectModelDrawer.renderMain) 한 프레임에 여러 번 그려도 서로 섞이지 않는다
--   칸 가림 : 격자(gx, gy 가 가운데 칸. 안 주면 그리는 자리의 칸) 안에 쥐가 있을 수 없는 칸이 있을 때만 쓴다. 넘길 자리가 translate 셋과 scale 하나뿐이라
--            메시를 세 번 그린다: 한 번에 격자 네 줄씩. 번마다
--              translate x, y = 그 네 줄의 칸 표 (두 줄씩 한 수: 앞줄 + 뒷줄 x 2048)
--              translate z    = 밝기 (빨강 + 초록 x 128 + 파랑 x 16384, 각 0~127)
--              scale          = 몇 번째인지(1~3) x 262144 + 그리는 자리가 격자 가운데 칸에서 얼마나 떨어져 있는지 (x, y 각각 (칸 + 8) x 32, 0~511. y 쪽에 512 를 곱해 더한다)
--            셰이더는 쥐마다 서 있는 칸을 셈해 그 칸의 비트가 꺼져 있으면 그리지 않는다. 격자 밖의 쥐는 가리지 않는다.
--            scale 이 1 이면 가림 없이 한 번만 그린다 (translate = 밝기 그대로). 수는 전부 2^22 아래 정수라 엔진의 float 셈을 거쳐도 그대로다
--   wave    : 랫스웜이면 그 파도 기록. 물·허공에 더해 파도가 나온 칸에서 시선이 막힌 칸도 가린다 (waveMask)
local function emitObj(sq, x, y, h, r, g, b, gx, gy, wave)
    local obj = getObj(sq)
    if not obj then return end
    sq:interpolateLight(_objLight, x % 1, y % 1)
    local lr = math.min(_objLight:getR() * OBJ_LIGHT, 1)
    local lg = math.min(_objLight:getG() * OBJ_LIGHT, 1)
    local lb = math.min(_objLight:getB() * OBJ_LIGHT, 1)
    _objCol:set(math.min(r, 1), math.min(g, 1), math.min(b, 1), 1)
    local z = h + OBJ_Z
    if sq:getProperties():propertyEquals("FootstepMaterial", "Carpet") then z = z + OBJ_CARPET_Z end
    gx, gy = gx or math.floor(x), gy or math.floor(y)
    local now = getTimestampMs()
    local m = wave and waveMask(wave, gx, gy, sq:getZ(), now) or maskFor(gx, gy, sq:getZ(), now)
    if m.blocked == 0 then
        _objTr:setComponent(0, -1.5 * lr)
        _objTr:setComponent(1, 1.5 * lg)
        _objTr:setComponent(2, 1.5 * lb)
        _objSm:setScale(1)
        obj:render(x - 0.5, y - 0.5, z, _objCol, false, false, nil)
        return
    end
    if now - _maskLogAt >= MASK_LOG_MS and m ~= _maskLogKey then
        _maskLogAt, _maskLogKey = now, m
        print(LOG .. "tile mask: rats hidden on " .. m.blocked .. " of 121 tiles (water=" .. m.water .. " noFloor=" .. m.air .. " noSquare=" .. m.none
            .. " noSight=" .. m.wall .. ") grid center=" .. gx .. "," .. gy .. "," .. sq:getZ() .. string.format(" draw at=%.2f,%.2f", x, y)
            .. (wave and " swarm" or ""))
    end
    local ux = math.max(0, math.min(511, math.floor((x - gx + 8) * 32)))
    local uy = math.max(0, math.min(511, math.floor((y - gy + 8) * 32)))
    _objTr:setComponent(2, 1.5 * (math.floor(lr * 127 + 0.5) + math.floor(lg * 127 + 0.5) * 128 + math.floor(lb * 127 + 0.5) * 16384))
    for part = 1, 3 do
        local i = part * 4 - 3
        _objTr:setComponent(0, -1.5 * (m[i] + m[i + 1] * 2048))
        _objTr:setComponent(1, 1.5 * (m[i + 2] + (m[i + 3] or 2047) * 2048))
        _objSm:setScale(part * 262144 + uy * 512 + ux)
        obj:render(x - 0.5, y - 0.5, z, _objCol, false, false, nil)
    end
end

-- 쥐 메시를 한 번 그린다. r·g·b = 셰이더에 넘길 값. gx, gy = 칸 가림 격자의 가운데 칸 (안 주면 그리는 자리의 칸). wave = 랫스웜이면 그 파도 기록
local function emit(sq, x, y, h, r, g, b, gx, gy, wave)
    if _vpDraws then
        _vpDraws[#_vpDraws + 1] = { x = x, y = y, h = h, r = r, g = g, b = b }
        return
    end
    emitObj(sq, x, y, h, r, g, b, gx, gy, wave)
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

-- 랫스웜이 끊겼다.
-- 먼 쥐는 거두기 시작하자마자 달려오므로, 도중에 장판으로 되돌리면 300마리가 제 궤도로 순간이동한다 (0.4초에 최대 1.6칸, 0.8초에 3.2칸).
-- 그래서 달려오던 쥐는 끝까지 코트에 들어가게 두고(f.cut), 다 들어간 뒤 render 가 처음부터 다시 푼다. 이미 다 들어갔으면 바로 푼다.
-- force = 콜랩스가 바로 이어진다: 콜랩스가 제 시간으로 다시 거두므로 여기서 끝낸다 (예전 방식 그대로)
local function endRetrieve(f, force)
    if not f.sw0 then return end
    local now = KnoxClock.now()
    local ms = now - f.sw0
    if force then
        if ms >= SWARM_KEEP_MS then f.t0, f.pack, f.lag0 = now, nil, nil end
        f.sw0, f.cut = nil, nil
    elseif ms / 1000 >= RECALL_END_S then
        f.sw0, f.pack, f.lag0, f.cut = nil, nil, nil, nil
        f.t0 = now
        if f.snd then f.snd.RatPour = nil end
    else
        f.cut = true
    end
    print(LOG .. "swarm retrieve cut zid=" .. tostring(f.zid) .. " ms=" .. tostring(ms) .. " force=" .. tostring(force == true) .. " finishFirst=" .. tostring(f.cut == true))
end

--- 쥐가 아직 안 나간 파도를 없앤다 (맞아서 스킬이 끊겼을 때)
function F.cancelWave(z)
    for i = #_waves, 1, -1 do
        local w = _waves[i]
        if w.z == z and (KnoxClock.now() - w.s0) / 1000 < C.DASH_OUT_A_S then
            table.remove(_waves, i)
            local f = _fields[keyOf(z)]
            if f then endRetrieve(f) end
            print(LOG .. "wave cancelled zid=" .. tostring(w.zid))
        end
    end
end

--- 이 컬티스트의 파도가 더는 때리지 않게 한다: 안 나간 파도는 없애고, 나간 파도는 그림만 끝까지 달린다
function F.disarm(z)
    F.cancelWave(z)
    for i = 1, #_waves do
        if _waves[i].z == z then _waves[i].off = true end
    end
end

--- 배니시가 취소됐다: 잠기거나 솟는 그림을 지운다. 장판은 서버의 Field 알림이 다시 깐다
function F.abortVanish(z)
    local f = _fields[keyOf(z)]
    if f and (f.col0 or f.rise0) then drop(keyOf(z), "vanish cancelled") end
end

--- 도는 쥐를 코트 속으로 거두고 장판을 끈다. quiet = 회수 소리를 내지 않는다 (너바나는 제 소리가 있다)
function F.recall(k, quiet)
    local f = _fields[k]
    if not f then return end
    if f.sw0 then
        -- 랫스웜으로 거두는 중: 그대로 이어서 거두고, 이미 다 거뒀으면 장판만 끈다
        local s0 = f.sw0
        f.sw0, f.cut = nil, nil
        if (KnoxClock.now() - s0) / 1000 >= RECALL_END_S then
            drop(k, "recalled in swarm")
        else
            f.s0, f.quiet = s0, true
        end
        return
    end
    F.freezeCenter(f)
    f.s0 = KnoxClock.now()
    f.quiet = quiet
    f.rise0 = nil
    print(LOG .. "recall zid=" .. tostring(f.zid))
end

--- 랫스웜 파도: 코트에서 나온 쥐가 (dx, dy) 방향으로 돌진한다. 장판이 있으면 그대로 돈다. snap = 즉발(30마리, 준비 동작 없음)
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
    endRetrieve(f, true)
    if not f.s0 then F.freezeCenter(f) end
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

--- 아직 안 솟은 쥐기둥을 취소한다: 모이던 쥐가 왔던 길로 흩어진다. 반환: 취소한 것이 있으면 true
function F.cancelSpout(z)
    local now, any = KnoxClock.now(), false
    local f = _fields[keyOf(z)]
    if f then f.cast = nil end
    for i = 1, #_spouts do
        local e = _spouts[i]
        local mine = (e.zobj ~= nil and e.zobj == z) or (e.zobj == nil and e.zid == z:getOnlineID())
        if mine and not e.back and not e.judged and now - e.t0 < C.SPOUT_HIT_MS - C.SPOUT_AIM_MS then
            e.back, e.g0, any = now, (now - e.t0) / 1000 * C.SPOUT_SPEED, true
        end
    end
    return any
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

function F.records()
    return _fields, _waves, _spouts, _litters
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
    if not f then return end
    if f.col0 then
        f.dest = dest
    elseif f.rise0 and KnoxClock.now() - f.rise0 <= C.VANISH_LATE_MS then
        -- 방송이 라이즈보다 조금 늦게 왔다: 쥐탑이 보이기 전이라 자리만 옮긴다
        f.x, f.y, f.h = tonumber(dest.x2), tonumber(dest.y2), tonumber(dest.z2)
        f.dx, f.dy = tonumber(dest.dx2), tonumber(dest.dy2)
        f.ang = angleOf(f.dx, f.dy)
    end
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
    elseif seq == "strike" then
        local f = _fields[k]
        if f and opts and tonumber(opts.dx) and tonumber(opts.dy) then
            f.cast = { x = tonumber(opts.dx) * SPIN_CAST, y = -tonumber(opts.dy) * SPIN_CAST, t0 = KnoxClock.now() }
            print(LOG .. "orbit center moves to spout zid=" .. tostring(f.zid))
        end
    elseif seq == "swarm" or seq == "swarmOnly" then
        local dx, dy = opts and tonumber(opts.dx), opts and tonumber(opts.dy)
        if not dx or not dy then
            local v = z:getForwardDirection()
            dx, dy = v:getX(), v:getY()
        end
        local f = _fields[k]
        if seq == "swarm" and f and not f.s0 and not f.col0 then
            F.freezeCenter(f)
            f.rise0, f.fixed, f.cut = nil, false, nil
            f.sw0 = KnoxClock.now()
            print(LOG .. "swarm retrieve zid=" .. tostring(f.zid))
        end
        F.wave(z, z:getX(), z:getY(), z:getZ(), dx, dy, seq == "swarmOnly")
    elseif seq == "death" then
        -- 너바나: 깔려 있던 장판은 몸속으로 빨려 들어간다. 돌진·라이즈 중이면 그대로 끝나게 둔다
        local f = _fields[k]
        if f and not f.s0 and not f.col0 and not f.rise0 then
            F.recall(k, true)
        end
    elseif seq == "vanish" then
        if not _fields[k] then F.release(k, z, z:getX(), z:getY(), z:getZ(), -60000) end
        F.collapse(k, opts.dx, opts.dy, opts.dest)
    end
end

local function renderLitters(now)
    if #_litters == 0 then return end
    local ok = canDraw()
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
            if ok and sq then
                emit(sq, e.x, e.y, e.h, -e.lim0, -S, -e.lim1)
            end
        end
    end
    _litters = keep
end

-- 쥐기둥: 장판과 같은 메시를 솟는 자리에 한 번 더 그린다
local function renderSpouts(now)
    if #_spouts == 0 then return end
    local ok = canDraw()
    local keep = {}
    for i = 1, #_spouts do
        local e = _spouts[i]
        local g = (now - e.t0) / 1000 * C.SPOUT_SPEED   -- 셰이더의 쥐기둥 시간 (1배속 기준)
        if e.back then g = e.g0 - (now - e.back) / 1000 end
        if g >= 0 and g < SPOUT_END_S then
            keep[#keep + 1] = e
            local sq = getCell():getGridSquare(math.floor(e.x), math.floor(e.y), e.h)
            if ok and sq then
                emit(sq, e.x, e.y, e.h, -SPOUT_PUSH, -(300 + g), e.ang / math.pi)
            end
        end
    end
    _spouts = keep
end

local function renderWaves(now)
    if #_waves == 0 then return end
    local ok = canDraw()
    local keep = {}
    for i = 1, #_waves do
        local w = _waves[i]
        local z, S = w.z, (now - w.s0) / 1000
        if S <= (w.few and C.SNAP_END_S + 0.4 or SWARM_END_S) and not (z and z:isDead()) then
            keep[#keep + 1] = w
            -- 돌진이 시작된 뒤에는 컬티스트가 걸어가도 파도가 따라 밀리지 않게 자리를 고정한다
            if z and not w.pinned and S < C.DASH_OUT_A_S and z:getCurrentSquare() then w.x, w.y, w.h = z:getX(), z:getY(), z:getZ() end
            local sq = getCell():getGridSquare(math.floor(w.x), math.floor(w.y), math.floor(w.h))
            if ok and sq and S >= WAVE_S_MIN then
                -- 빨강 -60 = T: 다 풀린 장판과 같은 값
                local gx, gy = waveGrid(w)
                emit(sq, w.x, w.y, w.h, -60, -(w.few and 400 + S or S), w.ang / math.pi, gx, gy, w)
            end
        else
            print(LOG .. "wave end zid=" .. tostring(w.zid))
        end
    end
    _waves = keep
end

-- 회전 중심이 가야 할 자리 (모델 좌표)와 모이는 정도(0 | 1). 이 컬티스트의 쥐기둥이 살아 있으면 그 자리, 아니면 0, 0, 0
local function spinTarget(f, now)
    for i = #_spouts, 1, -1 do
        local e = _spouts[i]
        if ((e.zobj ~= nil and e.zobj == f.z) or (e.zobj == nil and e.zid == f.zid)) and not e.back then
            f.cast = nil
            if (now - e.t0) >= C.seqMs("strike") - C.SPOUT_AIM_MS then return 0, 0, 0 end   -- 동작이 끝났다
            local x, y = (e.x - f.x) / 1.5, -(e.y - f.y) / 1.5
            local d = math.sqrt(x * x + y * y)
            if d > SPIN_MAX then x, y = x * SPIN_MAX / d, y * SPIN_MAX / d end
            return x, y, 1
        end
    end
    local c = f.cast
    if c then
        if now - c.t0 < SPIN_CAST_MS then return c.x, c.y, 1 end
        f.cast = nil
    end
    return 0, 0, 0
end

-- 중심을 한 걸음 옮긴다 (임계 감쇠 스프링: 출렁이지 않고, 도중에 목표가 바뀌어도 안 튄다)
local function stepCenter(f, now)
    local tx, ty, tm = spinTarget(f, now)
    local s = f.spin
    if not s then
        if tm == 0 then return end
        s = { x = 0, y = 0, vx = 0, vy = 0, m = 0, vm = 0, turn = 0, t = now }
        f.spin = s
    end
    local dt = math.max(0, math.min(now - s.t, 100)) / 1000
    s.t = now
    local e = math.exp(-SPIN_W * dt)
    local ox, oy = s.x - tx, s.y - ty
    local ax, ay = (s.vx + SPIN_W * ox) * dt, (s.vy + SPIN_W * oy) * dt
    s.x, s.y = tx + (ox + ax) * e, ty + (oy + ay) * e
    s.vx, s.vy = (s.vx - SPIN_W * ax) * e, (s.vy - SPIN_W * ay) * e
    local om = s.m - tm
    local am = (s.vm + SPIN_W * om) * dt
    s.m = math.max(0, math.min(1, tm + (om + am) * e))
    s.vm = (s.vm - SPIN_W * am) * e
    -- 한계에서 멈추면 그 뒤로는 모여도 더 빨라지지 않는다 (스파우트 약 30번 뒤부터 쥐가 오히려 느려졌다). 멈추지 않고 되감는다
    local turn = math.max(0, s.turn + s.m * dt - (1 - s.m) * TURN_BACK * dt)
    if turn >= TURN_WRAP then
        turn = turn - TURN_WRAP
        print(LOG .. "turn wrapped zid=" .. tostring(f.zid))
    end
    s.turn = turn
    if tm == 1 then s.back = nil end
    if tm == 0 and not s.back and s.m < 0.01 then
        s.back = true
        print(LOG .. "orbit center back zid=" .. tostring(f.zid) .. string.format(" turn=%.1f", s.turn))
    end
    if s.back and s.turn < 0.004 then f.spin = nil end
end

-- 두 값을 정수 하나로 (셰이더가 푼다). r = 값의 범위 +-r, n = 가장 큰 칸 번호
local function step(v, lo, hi, n)
    return math.floor(math.max(0, math.min(1, (v - lo) / (hi - lo))) * n + 0.5)
end
local function pack(x, y, r, n, base)
    return step(x, -r, r, n) + step(y, -r, r, n) * base
end

--- 회수나 콜랩스가 시작된다: 지금 중심을 적어 두고, 가운데로 되돌리는 건 셰이더에 맡긴다
-- 걷기 치우침(f.lag)도 같이 얼린다: 중심에는 그 반대 값이 들어가고, 그리는 자리는 f.lag0 을 backK 로 줄여 가며 쓴다
function F.freezeCenter(f)
    local s, b = f.spin, f.lag
    f.spin, f.cast = nil, nil
    f.pack, f.pack2 = nil, nil
    f.lag, f.lag0 = nil, nil
    local hb = b ~= nil and b.x * b.x + b.y * b.y > 0.000016
    if not s and not hb then return end
    local cx, cy = (s and s.x or 0) - (hb and b.x or 0), (s and s.y or 0) - (hb and b.y or 0)
    local turn = step(s and s.turn or 0, 0, 4095 / 32, 4095)
    f.pack = pack(cx, cy, 2.2, 62, 64) + math.floor(turn / 512) * 2097152
    f.pack2 = (turn % 512 + step(s and s.m or 0, 0, 1, 7) * 512) * 4096
    if hb then f.lag0 = { x = b.x, y = b.y } end
end

-- 셰이더 backK 와 같은 곡선: 얼린 중심이 0.6초에 걸쳐 0 으로 돌아간다
local function backK(t)
    local x = math.max(0, math.min(1, t / 0.6))
    return 1 - x * x * (3 - 2 * x)
end

-- 장판 고정을 푼다. 그리던 자리와 컬티스트 자리의 차이는 follow 가 서서히 줄인다 (한 번에 옮기면 쥐 300마리가 같이 튄다)
local function unfix(f, z, now)
    f.fixed = false
    local sx, sy = f.x - z:getX(), f.y - z:getY()
    if sx * sx + sy * sy > 9 then sx, sy = 0, 0 end   -- 3칸 넘게 다르면 그리던 자리가 틀린 것이다: 바로 옮긴다
    f.slipX, f.slipY, f.slipT = sx, sy, now
    print(LOG .. "field follows again zid=" .. tostring(f.zid) .. string.format(" slip=%.2f,%.2f", sx, sy))
end

local function follow(f, z, now)
    local sx, sy = f.slipX, f.slipY
    if sx then
        local e = math.exp(-SLIP_W * math.max(0, math.min(now - f.slipT, 100)) / 1000)
        sx, sy, f.slipT = sx * e, sy * e, now
        if sx * sx + sy * sy < 0.000025 then sx, sy = nil, nil end
        f.slipX, f.slipY = sx, sy
    end
    f.x, f.y, f.h = z:getX() + (sx or 0), z:getY() + (sy or 0), z:getZ()
end

-- 걷기 치우침을 한 걸음 옮긴다 (모델 좌표, 스파우트 중심과 같은 스프링 SPIN_W). on = 보통 장판일 때만 처진다
-- 속도는 좌표 차이로 재고 LAG_SMOOTH 로 고른다. 1칸 넘게 뛴 프레임(순간이동)은 속도로 치지 않는다
local function stepLag(f, z, now, on)
    if not z or not z:getCurrentSquare() then return end
    local zx, zy = z:getX(), z:getY()
    local dt = f.lagT and math.max(0, math.min(now - f.lagT, 100)) / 1000 or 0
    if dt > 0 then
        local jx, jy = zx - f.lagX, zy - f.lagY
        if jx * jx + jy * jy < 1 then
            local a = math.min(1, dt / LAG_SMOOTH)
            f.lagVx = f.lagVx + (jx / dt - f.lagVx) * a
            f.lagVy = f.lagVy + (jy / dt - f.lagVy) * a
        end
    elseif not f.lagT then
        f.lagVx, f.lagVy = 0, 0
    end
    f.lagT, f.lagX, f.lagY = now, zx, zy
    if not on then return end
    local tx, ty = 0, 0
    local sp = math.sqrt(f.lagVx * f.lagVx + f.lagVy * f.lagVy)
    if sp > 0.05 then
        local k = math.min(sp / LAG_FULL, 1) * (LAG_TILES / 1.5) / sp
        tx, ty = -f.lagVx * k, f.lagVy * k   -- 모델 좌표는 y 가 뒤집힌다
    end
    local b = f.lag
    if not b then
        if tx == 0 and ty == 0 then return end
        b = { x = 0, y = 0, vx = 0, vy = 0 }
        f.lag = b
        if not f.lagLogged then   -- 걷기 시작할 때마다 찍지 않는다
            f.lagLogged = true
            print(LOG .. "field starts trailing zid=" .. tostring(f.zid) .. string.format(" speed=%.2f tiles=%.1f", sp, LAG_TILES))
        end
    end
    if dt <= 0 then return end
    local e = math.exp(-SPIN_W * dt)
    local ox, oy = b.x - tx, b.y - ty
    local ax, ay = (b.vx + SPIN_W * ox) * dt, (b.vy + SPIN_W * oy) * dt
    b.x, b.y = tx + (ox + ax) * e, ty + (oy + ay) * e
    b.vx, b.vy = (b.vx - SPIN_W * ax) * e, (b.vy - SPIN_W * ay) * e
    if tx == 0 and ty == 0 and b.x * b.x + b.y * b.y < 0.000004 and b.vx * b.vx + b.vy * b.vy < 0.0001 then f.lag = nil end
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
                -- 라이즈 클립이 끝나면 고정을 푼다: 컬티스트가 걷기 시작했는데 장판이 남아 있다가 한 번에 밀리지 않게
                if f.fixed and f.rise0 and not f.col0 and now - f.rise0 >= RISE_FREE_MS then unfix(f, z, now) end
                if not f.fixed then follow(f, z, now) end
            end
        end
        -- 끊긴 랫스웜(f.cut)은 마지막 쥐가 코트에 들어가자마자 다시 푼다
        if f.sw0 and (now - f.sw0) / 1000 >= (f.cut and RECALL_END_S or SWARM_BACK_S) then
            f.sw0, f.pack, f.lag0, f.cut = nil, nil, nil, nil
            f.t0 = now
            if f.snd then f.snd.RatPour = nil end   -- 쏟아지는 소리를 다시 낸다 (cultist_sound.lua)
            print(LOG .. "field pours out again zid=" .. tostring(f.zid))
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
                if f.fixed then
                    if z and z:getCurrentSquare() then unfix(f, z, now) else f.fixed = false end
                end
                print(LOG .. "rise done, field circling zid=" .. tostring(f.zid))
            end
        end
        local inCoat = false
        if f.sw0 then
            S = (now - f.sw0) / 1000
            inCoat = S > RECALL_END_S   -- 전부 코트 속이다. 돌진 쥐는 renderWaves 가 그린다
        end
        if f.s0 then
            S = (now - f.s0) / 1000
            if S > RECALL_END_S then gone = "recalled" end
        end
        if f.col0 or f.rise0 or f.s0 then f.kept = now end
        stepLag(f, z, now, S < 0 and not f.fixed)
        if not gone and z and (now - f.kept) / 1000 > KEEP_S then gone = "no word from server" end
        if gone then
            dead = dead or {}
            dead[#dead + 1] = { k, gone }   -- 도는 표에서 바로 지우지 않는다
        else
            local sq = getCell():getGridSquare(math.floor(f.x), math.floor(f.y), math.floor(f.h))
            if canDraw() and sq and not inCoat then
                do
                    local green, blue = -S, f.ang / math.pi
                    local ox, oy = 0, 0   -- 걷기 치우침만큼 메시를 옮겨 그린다 (모델 좌표)
                    if S < 0 then
                        stepCenter(f, now)
                        local s, b = f.spin, f.lag
                        local hb = b ~= nil and b.x * b.x + b.y * b.y > 0.000016
                        if s or hb then
                            -- 넘기는 중심 = 스파우트 중심 - 걷기 치우침
                            local cx, cy = (s and s.x or 0) - (hb and b.x or 0), (s and s.y or 0) - (hb and b.y or 0)
                            local cvx, cvy = (s and s.vx or 0) - (hb and b.vx or 0), (s and s.vy or 0) - (hb and b.vy or 0)
                            local d = math.max(0.02, math.sqrt(cx * cx + cy * cy))
                            local turn = step(s and s.turn or 0, 0, 65535 / 1024, 65535)
                            local out = (cvx * cx + cvy * cy) / d
                            green = (step(out, -4, 4, 62) + (turn % 1024 + step(s and s.m or 0, 0, 1, 254) * 1024) * 64 + 1) / 16777216
                            blue = -(pack(cx, cy, 2.2, 510, 512) + math.floor(turn / 1024) * 262144)
                            if hb then ox, oy = b.x, b.y end
                        end
                    elseif f.pack and not f.rise0 then
                        if f.lag0 then
                            local k = backK(f.col0 and S - 100 or S)
                            ox, oy = f.lag0.x * k, f.lag0.y * k
                        end
                        -- Kahlua 의 % 는 음수를 음수로 돌려준다 (표준 Lua 와 다르다): 먼저 한 바퀴 더한다. 음수가 섞이면 셰이더가 쥐를 전부 숨긴다
                        blue = -(math.floor(f.ang / (2 * math.pi) * 512 + 512.5) % 512 * 4096 + f.pack) - 2
                        green = -1000 - (f.pack2 + (f.col0 and 2048 or 0) + math.min(2047, math.floor((f.col0 and S - 100 or S) * 512 + 0.5)))
                    end
                    -- 그리는 자리가 속한 칸을 넘긴다: 엔진이 깊이를 (그리는 좌표) - (넘긴 칸의 청크) 로 셈해서(ItemModelRenderer.init),
                    -- 컬티스트 칸을 그대로 넘기면 처진 자리가 옆 청크로 넘어갈 때 깊이가 어긋난다
                    local dx, dy, dsq = f.x + ox * 1.5, f.y - oy * 1.5, sq
                    if ox ~= 0 or oy ~= 0 then
                        dsq = getCell():getGridSquare(math.floor(dx), math.floor(dy), math.floor(f.h)) or sq
                    end
                    emit(dsq, dx, dy, f.h, -T, green, blue)
                    if not f.drawn then
                        f.drawn = true
                        print(LOG .. "first draw zid=" .. tostring(f.zid) .. string.format(" T=%.2f S=%.2f", T, S)
                            .. " path=" .. (_vpDraws and "viewpoint" or "object"))
                    end
                end
            end
        end
    end
    if dead then
        for i = 1, #dead do drop(dead[i][1], dead[i][2]) end
    end
end
-- render 는 그리기와 함께 장판의 진행(콜랩스 -> 라이즈, 다시 풀림, 끄기, 회전 중심)도 맡는다.
-- 아이소: 바닐라 월드 렌더가 부른다. Viewpoint 1·3인칭: 이 이벤트가 평소 발화하지 않으므로(건축 커서 때만) OnTick 에서 돌린다.
Events.RenderOpaqueObjectsInWorld.Add(function()
    if VIEW.isPerspective() then return end
    render()
end)

Events.OnTick.Add(function()
    if not VIEW.isPerspective() then
        if KnoxVariantsVP.rat then KnoxVariantsVP.rat = nil end
        return
    end
    _vpDraws = {}
    local ok, err = pcall(render)
    local draws = _vpDraws
    _vpDraws = nil
    if not ok then
        print(LOG .. "perspective update failed err=" .. tostring(err))
        return
    end
    KnoxVariantsVP.rat = { at = getTimestampMs(), n = #draws, list = draws }
    if not _vpLogged and #draws > 0 then
        _vpLogged = true
        print(LOG .. "perspective view: rat meshes handed to the Viewpoint compat mod n=" .. tostring(#draws)
            .. " javaSeen=" .. tostring(KnoxVariantsVP.javaAt ~= nil))
    end
end)

-- ───────── 명중 판정 (이 클라의 플레이어만) ─────────
-- 화면에 보이는 쥐와 내 실제 위치로 정한다. 맞았으면 바로 날아가면서 서버에 알리고, 서버가 확인해 물림 피해를 넣고 남들에게 Throw 를 방송한다.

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

local SAFE_PAD_MS = 200   -- 서버가 세는 시각이 전해지는 만큼 늦다. 먼저 날아가면 서버가 무시해 피해 없이 날아가기만 한다
-- spout = 랫 스파우트: 날아가는 동작만 끝나면 누워 있거나 일어나는 중에도 다시 맞는다 (12-27 사용자). 랫스웜·즉발 스웜은 다 일어난 뒤에.
-- 서버 KnoxCultistServer.lua 의 hittable 과 같은 규칙이다. 같이 바꿀 것
local function canHit(p, h, spout)
    if not (C.validPlayer(p) and math.floor(p:getZ()) == math.floor(h) and p:getVehicle() == nil) then return false end
    if spout then return KnoxClock.now() >= THROW.flyUntil(p) + SAFE_PAD_MS end
    return not THROW.active(p) and KnoxClock.now() >= THROW.safeUntil(p) + SAFE_PAD_MS
end

local function judgeSpout(e, p, now)
    if now - e.t0 < C.SPOUT_HIT_MS - C.SPOUT_AIM_MS then return false end
    local x, y = p:getX() - e.x, p:getY() - e.y
    local d = math.sqrt(x * x + y * y)
    if canHit(p, e.h, true) then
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
    local snap = f.few == true   -- 즉발 스웜: 6칸, 1.2배속. 맞으면 맞은 자리에서 3칸만 밀린다 (KnoxCultistThrow kind = "snap")
    local tiles, outB, endS = C.dashOf(snap)
    if s < C.DASH_OUT_A_S or s > endS or not canHit(p, f.h) then return end
    local px, py = p:getX() - f.x, p:getY() - f.y
    local along = px * f.dx + py * f.dy
    local side = math.abs(px * f.dy - py * f.dx)
    if along <= 0 or along > tiles or s < THROW.waveTime(along, snap) then return end
    if along < C.dashReach(s - outB, snap) - 0.4 then return end
    if side > C.DASH_HALF_W + math.tan(math.rad(C.DASH_FAN_DEG)) * along then return end
    if not C.swarmOpen(f.x, f.y, f.h, p:getX(), p:getY(), p:getZ()) then return end   -- 막던 것이 부서지기 전에는 그 뒤까지 안 닿는다
    local r = math.max(math.sqrt(px * px + py * py), 0.01)
    local ux, uy = px / r, py / r
    local v = p:getForwardDirection()
    f.hit[p] = true
    -- 등 돌리고 있으면(가는 쪽을 보고 있으면) 엎어지고, 마주 보고 있으면 뒤로 넘어간다
    report(p, snap and "snap" or "swept", f.zid, f.z, ux, uy, r, v:getX() * ux + v:getY() * uy > 0)
end

Events.OnTick.Add(function()
    if #_waves == 0 and #_spouts == 0 then return end
    local now = KnoxClock.now()
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p then
            for j = 1, #_spouts do
                local e = _spouts[j]
                if (e.zid or e.zobj) and not e.back and not (e.judged and e.judged[i]) and judgeSpout(e, p, now) then
                    e.judged = e.judged or {}
                    e.judged[i] = true
                end
            end
            for j = 1, #_waves do
                local w = _waves[j]
                if w.z and not w.off and not w.hit[p] then judgeDash(w, p, now) end
            end
        end
    end
end)
