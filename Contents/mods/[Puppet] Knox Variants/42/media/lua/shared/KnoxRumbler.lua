-- KnoxRumbler: 럼블러(자폭형 특수좀비) 공용 상수와 통신 경로 (B42).
--
-- [동작]
--   표적이 없으면 바닐라 걷기. 표적을 인식하면 몸을 말아(curl) 공처럼 굴러 쫓는다(roll).
--   구르다 플레이어에게 닿으면 들이받기: 체력 -10, 70% 긁힘, 맞은 사람은 비틀거림.
--     성공하면 같은 방향으로 3칸쯤 더 구른 뒤(over) 넘어지고(down) 바닐라 일어나기로 일어난다.
--   구르다 구조물·차에 STUCK_MS 동안 막히면 부풀어(swell) 터진다. 체력이 0 이 돼도 부풀어 터진다.
--   폭발: 반경 3칸 구조물 연소(산성), 플레이어 피해·화상, 로치 3구, 고름 장판. 시체는 안 남는다.
--   로치 3구는 무작위 방향(서로 120도)으로 6칸 날아가 착지한다. 비행 클립은 셋이 서로 다르다.
--   물기·두드리기·넘기·먹기 등 나머지 바닐라 동작은 전부 막는다.
--   기획: 프로젝트 문서 이 모드_럼블러_로직_전수조사_20261223.md
--
-- [체력 0 처리: 여유분 방식]
--   엔진 체력을 "설정 체력 + HP_BUFFER" 로 둔다. 서버가 체력이 HP_BUFFER 이하로 내려간 걸 보면 설정 체력이 0 이 된 것으로
--   치고 부풀기를 시작한다. 그동안 엔진상으로는 살아 있어서 바닐라 쓰러짐·랙돌이 끼어들지 않고, 죽음은 터지는 순간에 한 번만 난다.
--   ZombiePacket.health 가 short(x1000)라 합계가 32.7 을 넘으면 안 된다 -> 샌드박스 체력 최대 10.
--   한 방에 여유분까지 넘기는 즉사(z:Kill, 턱 찌르기 등)는 OnZombieDead 로 받아 DEATH_SWELL_MS 뒤 시체 자리에서 터뜨린다.
--   이 경우 부푸는 모습은 없고 소리만 난다.
--
-- [권위 분리] 슬래머(shared/KnoxSlammer.lua)와 같다.
--   * 단계 결정·피해·폭발은 서버(server/KnoxRumblerServer.lua). 단계를 모든 클라에 방송한다.
--   * 이동·자세·충돌 보고는 소유 클라, 들이받기 판정은 맞은 사람 클라(client/KnoxVariants/rumbler.lua).
--   * 애니메이션 변수는 네트워크로 안 가므로 클라마다 자기 좀비 객체에 세운다.
--
-- [애니메이션] AnimSets/zombie/*/KnoxRumbler_*.xml, 클립 anims_X/Zombie/Zombie_KnoxRumbler_*.x
--   굴러가기·말기·부풀기 노드는 재생 위치를 변수로 받는다(m_TrackTimeToVariable). 상태가 바뀌어 노드가 새로 떠도
--   같은 각도에서 이어지고, 이동량(Translation_Data)도 재생 위치를 따라간다.

require "KnoxSlammer"
require "KnoxVariantId"

KnoxRumbler = KnoxRumbler or {}
local R = KnoxRumbler

R.NET  = "KnoxRumbler"
R.KIND = "rumbler"

R.PH = { NONE = "none", ROLL = "roll", OVER = "over", DOWN = "down", SWELL = "swell" }

-- ── 애니메이션 변수 ──
R.VAR_PHASE = "KnoxRumblerPhase"   -- STRING: "curl" | "roll" | "fall" | "tuck" | "tuckback" | "swell"
R.VAR_CURL  = "KnoxRumblerCurl"    -- 말기 재생 위치 0~0.999
R.VAR_ROLL  = "KnoxRumblerRoll"    -- 한 바퀴 안의 위치 0~1 (0 = 똑바로 선 공)
R.VAR_TUCK  = "KnoxRumblerTuck"    -- 제자리 말기(tuck)·누워서 말기(tuckback) 재생 위치 0~0.999
R.VAR_SWELL = "KnoxRumblerSwell"   -- 부풀기 재생 위치 0~0.999

R.CURL_MS       = 733     -- 말기 클립 길이. 끝 각도 212도
R.TUCK_MS       = 633     -- 제자리 말기 클립 길이. 서 있다가 부풀기에 들어가면 먼저 재생한다. 부풀기 시간(2.5초) 안에 포함
R.TUCK_BACK_MS  = 733     -- 누워서 말기 클립 길이
R.TUCK_GETUP_AT = 0.4     -- 일어나는 중(바닥에서 뜬 뒤)이면 제자리 말기를 이 위치(쪼그려 앉은 자세)부터 재생한다
R.TUCK_FALL_MS  = 350     -- 넘어지기 시작하고 이만큼 지나야 누운 자세로 본다. 그 전엔 아직 공에 가깝다
R.TUCK_CURL_MAX = 0.25    -- 구르기용 말기가 이만큼 진행되기 전이면 아직 선 자세로 본다
R.CURL_END_ROLL = 0.589   -- 212 / 360. 말기가 끝나면 굴러가기를 이 위치에서 잇는다
-- 한 바퀴 시간(ms). 클립 0.6315초 / 0.80, / 0.90 = 바닐라 스프린터와 같은 이동 속도
R.ROLL_MS       = 789     -- 추격 3.63칸/초
R.ROLL_LUNGE_MS = 702     -- 달려들기 4.08칸/초

-- ── 체력 ──
R.HP_BUFFER = 20

-- ── 추격 ──
R.LOSE_TARGET_MS = 2000   -- 표적을 이만큼 잃고 있으면 몸을 편다

-- ── 들이받기 ──
R.RAM_DIST       = 0.85   -- 중심 사이 거리(칸). 바닐라 물기 시작 거리(0.72)보다 넓어야 물기 상태로 빠지기 전에 잡힌다
R.RAM_CLAIM_MAX  = 30     -- 서버: 클라가 알린 폭발 중심과 서버 럼블러 위치의 최대 거리. 서버 위치는 4~8칸 늦게 따라온다(12-23 실측, 8 이면 거절됨)
R.RAM_RETRY_MS   = 700    -- 들이받기 보고에 답(단계 변화)이 없으면 다시 판정한다
R.RAM_HEALTH     = 10
R.RAM_SCRATCH    = 70     -- % 긁힘 한 곳. 나머지는 부상 없음

-- ── 들이받은 뒤 더 구르기 ──
R.OVER_DIST_MIN  = 2.5    -- 이만큼 구른 뒤 등이 바닥 쪽인 각도가 오면 넘어진다 (평균 3칸)
R.OVER_DIST_MAX  = 4.0
R.OVER_FALL_FROM = 0.62   -- 넘어지기 좋은 각도 (한 바퀴 비율). 넘어지기 클립이 250도(0.69)에서 시작한다
R.OVER_FALL_TO   = 0.76
R.OVER_MAX_MS    = 1800
R.DOWN_MAX_MS    = 12000

-- ── 막힘 ──
R.STUCK_MS   = 3000
R.STUCK_DIST = 0.5
R.STUCK_SWELL_MS = 2500

-- ── 폭발 ──
R.STANDIN_MIN_MS = 1200                -- 즉사했을 때 남은 시간이 이보다 길어야 대역을 세운다 (짧으면 시체 자리에서 그냥 터진다)
R.DEATH_SWELL_MS = R.STUCK_SWELL_MS   -- 체력 0·즉사도 막힘 자폭과 같은 시간 (보고 피할 수 있게)
R.BLAST_R        = 3
R.BLAST_NEAR     = 1.5
R.BLAST_NEAR_HP  = 30
R.BLAST_FAR_HP   = 10
R.BLAST_MIN_HP   = 10     -- 폭발만으로는 체력이 이 밑으로 안 내려간다
R.NOISE_R        = 30
R.ROACH_OUTFIT   = "KnoxVariant_R03_00000"   -- 맨몸 로치 (처치 보상 없음)

-- ── 로치 발사 ──
-- 클립 Zombie_KnoxRoach_Launch*.X : 비행 0.8초 5.2칸 + 착지 0.4초 0.8칸. 이동은 Translation_Data, 높이는 뼈로만 (좀비 z 는 그대로).
-- 소유 클라가 클립 이동량으로 옮기므로 벽·차에 막히면 그 앞에서 멈춘 채 떨어진다. 끝 자세 = 기어가기 첫 자세.
R.VAR_LAUNCH      = "KnoxRoachLaunch"      -- STRING: R.LAUNCH_CLIPS 중 하나 (AnimSets/zombie-crawler/*/KnoxRoach_Launch_*.xml)
R.VAR_LAUNCH_T    = "KnoxRoachLaunchT"     -- 재생 위치 0~0.999
R.LAUNCH_CLIPS    = { "sway", "spin", "flip" }   -- 버둥거림 / 옆으로 한 바퀴 / 앞공중제비. 한 마리씩 다르게
R.LAUNCH_MS       = 1200
R.LAUNCH_WAIT_MS  = 3000                   -- 명령이 좀비보다 먼저 온다. 이 안에 로치가 안 보이면 버린다

-- ── 고름 장판 ──
R.PUDDLE_R  = 2
R.PUDDLE_MS = 30000
-- 폭발 파편 (클라 연출만, 판정 없음). 그림 번호 = textures/KnoxVariants/RumblerGib_<번호>.png
-- 1·2 팔, 3·4 다리, 5·6 살덩이, 7·8 겉가죽 붙은 살, 9 창자, 10 갈비 조각
-- n 개수, tex 돌려 쓸 그림, size 크기 배율, min·max 거리(칸), h 포물선 정점(층), fly 비행 ms, melt 떨어진 뒤 녹아 없어지는 ms, splat 착지 핏자국
-- 바닥에 남지 않는다 (12-24 사용자 지시): 떨어지는 즉시 납작하게 퍼지며 고름색으로 녹아 사라진다. melt 는 조각마다 0.8~1.3배
R.GIB_SETS = {
    { name = "limb",  n = 8,  tex = { 1, 2, 3, 4 },            size = 1.0,  min = 2.0, max = 5.5, h = 0.45, fly = 800, melt = 1400, splat = 6 },
    { name = "chunk", n = 12, tex = { 5, 6, 7, 8, 9, 10 },     size = 0.9,  min = 0.8, max = 4.5, h = 0.50, fly = 750, melt = 1100, splat = 4 },
    { name = "bit",   n = 18, tex = { 5, 6, 7, 8 },            size = 0.35, min = 0.5, max = 5.0, h = 0.60, fly = 650, melt = 700,  splat = 0 },
}
-- 그리는 시점. true = 월드를 그린 직후(OnPostRender): 월드와 같은 프레임에 그려져 카메라가 움직여도 안 떨린다.
-- false = UI 그리기 직전(OnPreUIDraw): UI 는 따로 낮은 주기(12-24 영상에서 40Hz, 월드 120Hz)로 그려져 카메라가 움직이면 조각이 떨린다.
-- true 에서 조각이 아예 안 보일 때만 false 로 돌린다
R.GIB_WORLD_PASS = true
R.GIB_MAX      = 160     -- 화면에 동시에 남는 조각 상한 (넘으면 오래된 것부터 뺀다)
R.GIB_MIST_N   = 5       -- 터지는 순간 퍼지는 피안개 덩이 수
R.GIB_MIST_MS  = 550

-- ── 소리 (scripts/Knox_rumbler_sounds.txt) ──
R.SND_ROLL   = "KnoxRumbler_Roll"
R.SND_RAM    = "KnoxRumbler_Ram"
R.SND_SWELL  = "KnoxRumbler_Swell"
R.SND_SWELL_SHORT = "KnoxRumbler_SwellShort"   -- 남은 시간이 1.5초 이하일 때 (부풀던 중 즉사)
R.SND_BURST  = "KnoxRumbler_Burst"
R.SND_PUDDLE = "KnoxRumbler_Puddle"

-- 터뜨린(또는 터질 예정인) 럼블러 표식. 좀비 modData -> 시체 modData 로 복사된다
R.BOOM_KEY = "KnoxRumblerBoom"

R.clientHandler = nil   -- function(command, args, zombie)         : client/KnoxVariants/rumbler.lua
R.serverHandler = nil   -- function(command, player, args, zombie) : server/KnoxRumblerServer.lua

function R.log(msg)
    print("[KnoxVariants][Rumbler] " .. msg)
end

function R.isRumbler(zombie)
    return zombie ~= nil and KnoxVariantId.kindOf(zombie) == R.KIND
end

-- 서버 -> 모든 클라. SP 는 직접 부른다(좀비 onlineID 가 전부 -1 이라 객체를 같이 넘긴다)
--   Phase { zid, ph, seq, dx, dy, ms }  Burst { zid, x, y, z }  DeadSwell { zid, x, y, z, ms }
--   DeadSwap { zid, nz, x, y, z, ms, seq } (zid = 즉사한 럼블러, nz = 그 자리에 세운 대역)
--   Launch { zid, dx, dy, clip } (zid = 로치)
function R.sendAll(command, args, zombie)
    if isServer() then
        sendServerCommand(R.NET, command, args)
    elseif R.clientHandler then
        R.clientHandler(command, args, zombie)
    end
end

-- 클라 -> 서버: Ram { zid, seq, dx, dy }(맞은 본인), OverEnd { zid, seq, d, why }(소유 클라)
function R.sendClaim(player, command, args, zombie)
    if isClient() then
        sendClientCommand(player, R.NET, command, args)
    elseif R.serverHandler then
        R.serverHandler(command, player, args, zombie)
    end
end

local function unit(x, y)
    if not x or not y then return nil, nil end
    local l = math.sqrt(x * x + y * y)
    if l < 0.0001 then return nil, nil end
    return x / l, y / l
end

-- ── 막힘: 표적(또는 보는) 방향 앞에 부술 구조물이나 차가 있는가 ─────────────────────────
local FACES = {
    { name = "N", dx = 0, dy = -1 }, { name = "S", dx = 0, dy = 1 },
    { name = "E", dx = 1, dy = 0 },  { name = "W", dx = -1, dy = 0 },
}
-- 반환: 면 이름, 막은 것 종류. 소유 클라가 부른다 (서버의 좀비 칸은 늦다)
function R.blockedFace(z, t)
    local sq = z:getCurrentSquare()
    if not sq then return nil end
    local f = z:getForwardDirection()
    local fx, fy = unit(f:getX(), f:getY())
    local tx, ty
    if t then tx, ty = unit(t:getX() - z:getX(), t:getY() - z:getY()) end
    local cell = getCell()
    local best, bestScore, bestWhat = nil, 0.35, nil
    for _, fc in ipairs(FACES) do
        local score = math.max(fx and (fx * fc.dx + fy * fc.dy) or -1, tx and (tx * fc.dx + ty * fc.dy) or -1)
        if score > bestScore then
            local op = cell:getGridSquare(sq:getX() + fc.dx, sq:getY() + fc.dy, sq:getZ())
            local what = nil
            if op then
                if op:getVehicleContainer() or sq:getVehicleContainer() then what = "vehicle"
                elseif sq:getDoorTo(op) and sq:isBlockedTo(op) then what = "door"
                elseif sq:getWindowTo(op) then what = "window"
                elseif sq:getHoppableTo(op) then what = "fence"
                elseif sq:isBlockedTo(op) then what = "wall"
                elseif not op:isFree(false) then what = "object" end
            end
            if what then best, bestScore, bestWhat = fc.name, score, what end
        end
    end
    return best, bestWhat
end

return R
