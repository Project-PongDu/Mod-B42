local _a = {}

local banshee = require("KnoxVariants/banshee")
local cultist = require("KnoxVariants/cultist")
local scorpia = require("KnoxVariants/scorpia")
require("KnoxVariants/plague_rat")
require "KnoxVariants/view"
require "KnoxRumbler"
local RUMB = KnoxRumbler

-- 좀비별 로컬 상태(체력 스냅샷·비명 쿨다운·이름표·벽등반 큐)의 테이블 키.
-- MP 는 onlineID 가 좀비마다 다르지만 싱글은 전부 -1 이다(서버에서만 발급:
-- IsoZombie.java onlineId 는 GameServer.server 일 때만 getUniqueZombieId()).
-- 그래서 싱글에서 onlineID 를 키로 쓰면 모든 특수좀비가 한 칸을 공유한다 -- 실측으로
-- 브루트(HP 5)가 다른 특좀의 체력 스냅샷(3)으로 깎이고, 죽은 특좀의 낮은 스냅샷이
-- 새로 소환된 특좀에 덮여 "소환되자마자 사망"했다. 싱글은 좀비 객체 자체를 키로 쓴다.
-- 객체 풀 재활용 오염은 OnZombieDead 정리가 그대로 막는다(같은 키로 지운다).
-- modData 의 KVVariantZid 는 객체를 담을 수 없어 계속 onlineID 를 쓴다.
local function zkey(zombie)
    if isClient() or isServer() then return zombie:getOnlineID() end
    return zombie
end

-- ═══════════════════════════════════════════════════════════════════════════
--  특수좀비 적용기: 전용 아웃핏을 입은 좀비에 종류별 스탯·행동·이름표를 건다.
--
--  종류·소환자 = 좀비가 입은 전용 아웃핏 KnoxVariant_<슬롯> + 옷 ID 변형 번호
--  (shared/KnoxVariantId.lua). 아웃핏은 청크 가상화·서버 재시작·시체·강령술 부활·MP 패킷을
--  모두 통과하므로, 서버 표식 패킷이나 레지스트리 없이 각 클라가 직접 알아본다.
--  modData["KVVariant"/"KVVariantSummoner"/"KVVariantZid"] 는 적용기가 매 틱 아웃핏에서
--  다시 채우는 클라 로컬 캐시일 뿐이다 (isTracer·이름표가 읽는다).
--
--    밴시     : 느린 스프린터(전용 달리기 노드). 첫 발견·놓칠 때·죽을 때 비명 + 포효 모션,
--               들은 좀비에게 표적 위치 전달. client/KnoxVariants/banshee.lua, shared/KnoxBanshee.lua.
--    브루트   : 스프린터, 넉다운 면역(keepstand),
--               공격 중 플레이어를 밀쳐냄(attackFromWindowsLunge).
--    로치     : HP 1, 크롤 전용 + 크롤 속도 3배.
--               AnimSets/zombie-crawler/*/roach_*.xml 노드가 KVRoach 애님 변수 조건으로 3배속 크롤을 재생한다.
--               외형은 하반신이 없는 몸통 크롤러: 아웃핏 KnoxVariant_03 의
--               KnoxRoachTorso_M/F 아이템(다리 마스크 + 내장 모델)과 Zombie_KnoxRoach_* 클립.
--    슬래머     : 빠른 걸음(바닐라 fast shambler) 고정, 평소엔 일반 좀비처럼 문다. 대상이 5칸 안이면
--               예고 후 직선 돌진, 닿은 플레이어는 넘어뜨리고 피해(돌진은 계속, 여러 명 관통),
--               벽·문·울타리에 막히면 문·창문·바리케이드를 부수거나 울타리를 휘고 자기가 넘어진다.
--               단계 결정은 서버(server/KnoxSlammerServer.lua), 연출·이동은 KnoxVariants/slammer.lua.
--               여기서는 종류 등록·체력·이름표만 한다.
--    럼블러     : 공처럼 굴러와 들이받고, 죽거나 막히면 부풀어 산성으로 터지는 자폭형. 물기·두드리기·넘기는 막는다.
--               단계 결정·폭발은 서버(server/KnoxRumblerServer.lua), 연출·이동은 KnoxVariants/rumbler.lua.
--               여기서는 종류 등록·체력·이름표만 한다.
--    스콜피아   : 등의 스파이크로 찌르는 원거리형. 평소엔 짧은 걷기, 쫓을 때는 6초마다 스파이크를 꽂고 8칸을 넘어간다(스트라이드).
--               넘어질 판정이 나면 스파이크로 버티고 다시 서고, 정면에서 밀치면 뼈날로 반격한다. 규칙은 shared/KnoxScorpia.lua, 처리는 KnoxVariants/scorpia.lua.
--               눈은 매우 좋고 귀는 어둡다 (SENSES).
--
--  권한 구조: 좀비는 클라이언트 권한이므로 서버는 전용 아웃핏 소환 + 소환자 번호만 하고
--  (server.lua VariantSpawn 핸들러), 실제 스탯/행동은 각 클라이언트의
--  OnZombieUpdate 적용기가 처리한다. 좀비 스트리밍/재사용으로 애님 변수가
--  풀리면 KVVariantInit 가드가 리셋되므로 다음 틱에 자동 재적용된다.
-- ═══════════════════════════════════════════════════════════════════════════

-- ── 종류별 체력 ──────────────────────────────────────────────────────────────
-- 종류별 체력 샌드박스 옵션. 값을 못 찾는 종류(sprinter)는 nil -> setHealth를
-- 아예 하지 않고 바닐라 기본 체력(ZombieLore.Toughness 기준)을 그대로 쓴다.
-- 참고: 바닐라 기본은 Normal=1.8~2.1 / Tough=3.5~3.8 / Fragile=0.5~0.8
-- (IsoZombie.DoZombieStats). 예전 하드코딩 값(브루트 3.0, 밴시·로치 1.0)은
-- 원래 수치를 그대로 쓴 것이라 일반좀비보다 오히려 약했다.
local HEALTH_OPT = {
    brute    = "KnoxVariants.Health_Brute",
    banshee = "KnoxVariants.Health_Banshee",
    roach    = "KnoxVariants.Health_Roach",
    tracer   = "KnoxVariants.Health_Tracer",
    slammer  = "KnoxVariants.Health_Slammer",
    rumbler  = "KnoxVariants.Health_Rumbler",
    cultist  = "KnoxVariants.Health_Cultist",
    scorpia  = "KnoxVariants.Health_Scorpia",
}

local function variantHealth(kind)
    local name = HEALTH_OPT[kind]
    if not name then return nil end
    local opt = getSandboxOptions():getOptionByName(name)
    if not opt then return nil end
    -- 럼블러는 엔진 체력에 여유분을 얹는다. 설정 체력이 다하면 서버가 부풀기를 시작한다 (shared/KnoxRumbler.lua)
    if kind == "rumbler" then return opt:getValue() + RUMB.HP_BUFFER end
    -- 컬티스트도 같다. 설정 체력이 다하면 서버가 너바나를 시작한다 (shared/KnoxCultist.lua)
    if kind == "cultist" then return opt:getValue() + KnoxCultist.HP_BUFFER end
    return opt:getValue()
end

-- 옷 진단: 특좀이 실제로 입은 아이템을 옷을 입은 직후 한 번 남긴다 (아웃핏 XML 검증용).
-- 위와 같은 이유로 init 시점이 아니라 isPersistentOutfitInit 이 선 뒤에 찍는다.
local function logDressOnce(zombie, kind, md)
    if md["KVDressLogged"] then return end
    if zombie:isUsingWornItems() then
        md["KVDressLogged"] = true
        print("[KVVariant] dressed kind=" .. tostring(kind) .. " zid=" .. tostring(zombie:getOnlineID())
            .. " skipped (worn-items mode)")
        return
    end
    if not zombie:isPersistentOutfitInit() then return end
    md["KVDressLogged"] = true
    local iv = zombie:getItemVisuals()
    local names = {}
    local n = iv and iv:size() or 0
    for i = 0, n - 1 do
        local v = iv:get(i)
        names[#names + 1] = v and tostring(v:getClothingItemName()) or "nil"
    end
    print("[KVVariant] dressed kind=" .. tostring(kind) .. " zid=" .. tostring(zombie:getOnlineID())
        .. " female=" .. tostring(zombie:isFemale()) .. " n=" .. tostring(n)
        .. " items=" .. table.concat(names, ","))
end

-- 고정 피부 (KnoxVariantId.FIXED_SKIN, 지금은 슬래머 회색). 옷을 입은 뒤 한 번 피부 텍스처 이름을 바꾸고
-- 다시 그린다. 근육 상체 옷은 회색 텍스처 한 장뿐이라 따로 고를 것이 없다.
-- 객체 재사용 시 modData 와 HumanVisual 이 같이 지워지므로 다시 입으면 다시 넣는다.
local function applyFixedSkin(zombie, kind, md)
    if md["KVSkinFixed"] then return end
    if not KnoxVariantId.FIXED_SKIN[kind] then return end
    if not zombie:isPersistentOutfitInit() then return end   -- 아직 옷을 안 입었다
    md["KVSkinFixed"] = true
    local hv = zombie:getHumanVisual()
    if not hv then
        print("[KVVariant] fixed skin failed (no HumanVisual) kind=" .. tostring(kind)
            .. " zid=" .. tostring(zombie:getOnlineID()))
        return
    end
    local before = hv:getSkinTexture()
    local changed = KnoxVariantId.applyFixedSkin(zombie, kind)
    -- SP 에선 서버 스캔이 같은 객체에 이름을 먼저 넣을 수 있다(changed=false). 그때도 모델은 옛 피부로
    -- 그려졌을 수 있으므로 처음 한 번은 항상 다시 그린다.
    zombie:resetModel()
    print("[KVVariant] fixed skin kind=" .. tostring(kind) .. " before=" .. tostring(before)
        .. " now=" .. tostring(hv:getSkinTexture()) .. " changed=" .. tostring(changed)
        .. " hair=" .. tostring(hv:getHairModel()) .. " beard=" .. tostring(hv:getBeardModel())
        .. " zid=" .. tostring(zombie:getOnlineID()))
end

-- 없는 부위에 걸리는 무작위 붕대·상처 제거 (KnoxVariantId.STRIP_VISUALS). 옷을 입은 뒤 한 번
local function stripVisualsOnce(zombie, kind, md)
    if md["KVVisualsStripped"] then return end
    if not KnoxVariantId.STRIP_VISUALS[kind] then return end
    if not zombie:isPersistentOutfitInit() then return end   -- 아직 옷을 안 입었다
    md["KVVisualsStripped"] = true
    local n = KnoxVariantId.stripBodyVisuals(zombie, kind)
    if n > 0 then zombie:resetModelNextFrame() end
    print("[KVVariant] body visuals removed kind=" .. tostring(kind) .. " n=" .. tostring(n)
        .. " zid=" .. tostring(zombie:getOnlineID()))
end

-- ── 1회 초기화 (클라별) ───────────────────────────────────────────────────────
-- 스탯류는 매 틱 재적용하면 안 되는 것들이라 KVVariantInit 애님 변수로
-- 가드. 변수는 좀비가 스트림 아웃되면 리셋 -> 다시 로드될 때 자동 재초기화.
-- 뛰는 종류는 setWalkType("sprintN") 이 아니라 바닐라 doSprinter() 로 만든다.
-- B42 setWalkType 은 걸음 이름만 바꾸고 speedType 은 그대로 둬서, 엔진은 이 좀비를 뛰는 좀비로
-- 보지 않았다(뛰는 좀비 울음·물기 소리, running 플래그, 덮치기 중 이동 처리 누락 —
-- IsoZombie.getVoiceSoundName / getZombieLungeSpeed / moveUnmodded 가 speedType == 1 을 본다).
-- doSprinter 는 speedType=1 + sprint1~5 걸음을 함께 정하고, 이후 다른 모드가 DoZombieStats 를
-- 불러도 speedType 을 따라 뛰는 걸음이 대부분 유지된다(doZombieSpeedInternal).
--
-- speedType 1 이면 바닐라가 추격 중 가끔 스스로 걸려 넘어지게 한다(IsoZombie.updateZombieTripping
-- -> BumpType "trippingFromSprint" -> bumped 상태 sprinterTripping 노드 Bob_RunStumble -> getup).
-- 브루트·트레이서·밴시는 KVNoTrip 애님 변수로 그 노드를 이 모드 노드
-- (AnimSets/zombie/bumped/KnoxNoTrip.xml)로 바꿔 넘어지지 않게 한다. 넘어짐 판정은
-- OnZombieUpdate 뒤(같은 update 의 3471줄)에 걸려 Lua 로 지우는 방식은 항상 늦으므로 애님 노드
-- 선택으로 막는다. 노드 선택은 매 프레임 변수 값으로 결정돼 타이밍 경쟁이 없다.
-- 뛰좀(sprinter)은 바닐라 뛰는 좀비와 같게 넘어짐을 그대로 둔다.
-- 밴시 (2026-12-08): 전엔 banshee.lua 가 BumpType 을 Lua 로 지웠는데, bumped 진입 뒤에 지워져 상태에 갇혀 굳는 일이 있어 여기로 옮겼다.
local NO_TRIP_KIND = { brute = true, tracer = true, banshee = true }

-- 검증 로그: 넘어짐 판정이 걸린 뒤 KnoxNoTrip 노드가 돌았는지(=bumped 상태 중 넘어지지 않음)
-- 확인용. 판정 1회당 한 번만 찍는다. 넘어졌다면 이 로그 뒤에 getup 이 보이고 onFloor=true 가 찍힌다.
local _tripSeen = {}
local function logTripOnce(zombie, kind)
    local k = zkey(zombie)
    if zombie:getVariableString("BumpType") == "trippingFromSprint" then
        if not _tripSeen[k] then
            _tripSeen[k] = true
            print("[KVVariant] sprint trip suppressed kind=" .. tostring(kind)
                .. " zid=" .. tostring(zombie:getOnlineID())
                .. " noTripVar=" .. tostring(zombie:getVariableBoolean("KVNoTrip"))
                .. " onFloor=" .. tostring(zombie:isOnFloor()))
        end
    elseif _tripSeen[k] then
        _tripSeen[k] = nil
    end
end

-- 슬래머 문 두드리기 해머링 (shared/KnoxSlammer.lua THUMP_* 머리 주석 참고).
--   VAR_THUMP: AnimSets/zombie/thump/KnoxSlammer_Thump.xml 의 BOOL 조건. 애니 변수는 네트워크로 안 가므로
--   이 적용기(OnZombieUpdate, 소유권과 무관하게 모든 클라에서 돈다)가 각자 세운다.
--   ThumpType 고정: 바닐라 ThumpState.enter 가 Rand(3)으로 고른 DoorClaw 면 나무문·판자에 손톱 긁는 소리가 나서
--   주먹질 클립과 안 맞는다. 해머링 노드가 클립은 덮으므로 ThumpType 은 타격음 선택에만 쓰인다.
--   enter 가 고른 값은 첫 ThumpFrame(진입 약 1.76초 뒤)보다 훨씬 먼저 여기서 바뀐다.
require "KnoxSlammer"
local SLAM = KnoxSlammer
local _slamThumpLogged = {}
local function updateSlammerThump(zombie)
    -- 낮은 울타리·막힘 해머링 (client/KnoxVariants/slammer.lua)
    if SLAM.clientBlockThumpUpdate then SLAM.clientBlockThumpUpdate(zombie) end
    -- 내려칠 때마다 기합 (client/KnoxVariants/slammer.lua, 모든 클라)
    if SLAM.clientThumpShoutUpdate then SLAM.clientThumpShoutUpdate(zombie) end
    -- 도어슬램 타격 판정(대상 클라)·먹기 차단(소유 클라) (client/KnoxVariants/slammer.lua)
    if SLAM.clientSlammerUpdate then SLAM.clientSlammerUpdate(zombie) end
    -- 물기 폐지: 재사용·부활 등으로 풀렸으면 다시 건다 (initVariant 주석)
    if not zombie:isNoTeeth() then
        zombie:setNoTeeth(true)
        print("[KVVariant] slammer noTeeth re-set zid=" .. tostring(zombie:getOnlineID()))
    end
    if not zombie:getVariableBoolean(SLAM.VAR_THUMP) then
        zombie:setVariable(SLAM.VAR_THUMP, true)
        print("[KVVariant] slammer thump var re-set zid=" .. tostring(zombie:getOnlineID()))
    end
    local tt = zombie:getVariableString("ThumpType")
    if tt and tt ~= "" and tt ~= SLAM.THUMP_TYPE then
        zombie:setVariable("ThumpType", SLAM.THUMP_TYPE)
        local k = zkey(zombie)
        if not _slamThumpLogged[k] then
            _slamThumpLogged[k] = true
            print("[KVVariant] slammer thump sound type " .. tostring(tt) .. " -> " .. SLAM.THUMP_TYPE
                .. " zid=" .. tostring(zombie:getOnlineID())
                .. " state=" .. tostring(zombie:getCurrentActionContextStateName()))
        end
    end
end

local function initVariant(zombie, kind)
    zombie:setVariable("KVNoTrip", NO_TRIP_KIND[kind] == true)
    -- 슬래머 해머링 노드 조건. 다른 종류는 false 로 둬서 재사용된 좀비 객체에 남지 않게 한다.
    zombie:setVariable(SLAM.VAR_THUMP, kind == "slammer")
    -- 밴시 느린 달리기·포효 노드 조건도 같은 이유로 다른 종류면 지운다
    if kind ~= "banshee" then banshee.clearVars(zombie) end
    -- 컬티스트 노드 조건도 같다. 컬티스트로 다시 쓰일 때도 죽는 자세가 남아 있을 수 있어 항상 지운다 (재생 중이면 매 틱 다시 세운다)
    cultist.clearVars(zombie)
    -- 스콜피아 걷기·서기·기어가기 노드 조건. 다른 종류는 false 로 둔다
    scorpia.clearVars(zombie)
    zombie:setVariable(KnoxScorpia.VAR_KIND, kind == KnoxScorpia.KIND)
    if kind == "brute" then
        -- 괴력(ZombieLore.Strength=1 스왑 + DoZombieStats)은 뺐다: B42 DoZombieStats 는
        -- strength == -1(최초 생성·재사용 리셋 직후)일 때만 근력을 정해 이 시점엔 효과가 없고,
        -- 근력은 문·창문·바리케이드·차량 공격 피해에만 쓰인다. 대신 시각·청각·인지·기억력만
        -- 다시 굴리는 부작용이 있었다.
        zombie:doSprinter()
    elseif kind == "banshee" then
        -- 밴시: 뛰는 좀비 (2026-12-07 사용자 결정, 스크리머 시절엔 기본 걸음)
        zombie:doSprinter()
    elseif kind == "roach" then
        zombie:setVariable("KVRoach", true)
        -- 로치: 빠른 걸음 고정 (speedType 2, 12-09 사용자 결정). 이동 속도는 크롤 노드 배속
        -- (AnimSets/zombie-crawler/walktoward/roach_move.xml m_SpeedScale)이 정하므로 speedType 과 무관하다.
        -- 고정하는 이유: 무작위 속도에서 speedType 1 이 걸리면 기는 좀비인데도 추격 중 넘어짐 판정
        -- (IsoZombie.updateZombieTripping, crawling 을 안 봄)과 스프린터 울음 세트가 붙는다.
        -- updateRoach 의 toggleCrawling -> DoZombieStats 는 speedType 이 -1 이 아니면 그대로 쓴다
        -- (determineZombieSpeed) -> 기어도 2 가 유지된다.
        zombie:doFastShambler()
    elseif kind == "sprinter" then
        -- 부활한 뛰좀 재적용 경로 (원 스폰은 서버 spawnZombies 가 처리)
        zombie:doSprinter()
    elseif kind == "tracer" then
        -- 트레이서: 뛰는 좀비.
        -- 이속은 DoZombieSpeeds()/speedMod 로 못 바꾼다 - 이 함수들이 만지는
        -- def.animFrameIncrease 는 구세대 2D 스프라이트 프레임 전진에만 읽히는 레거시 필드이고
        -- (3D 좀비 이동은 advanced animator 의 루트모션이 전담, B41·B42 같음),
        -- 실제 이속 조절은 locomotion 애님 노드의 m_SpeedScale 오버라이드로만 가능(TR locomotion 노드).
        zombie:doSprinter()
    elseif kind == "slammer" then
        -- 슬래머: 빠른 걸음 고정 (speedType 2, walkType "1"~"5", IsoZombie.doFastShambler).
        -- speedType 을 2 로 박아 두므로 이후 DoZombieStats 도 같은 속도로 다시 만든다.
        -- 돌진은 서버 단계 방송을 받아 KnoxVariants/slammer.lua 가 처리한다.
        zombie:doFastShambler()
        -- 물기 폐지 (12-09 결정): 바닐라 AttackState.animEvent 의
        -- AttackCollisionCheck 가 !isNoTeeth() 조건이라 바닐라 물기 피해 처리 전체가 꺼진다. 그 자리는 도어슬램
        -- (AnimSets/zombie/attack/KnoxSlammer_DoorSlam.xml)이 대신한다. 차량 안 대상 공격(AttackVehicleState)은
        -- noTeeth 를 안 보지만 물림만은 cantBite(= noTeeth)로 빠진다.
        zombie:setNoTeeth(true)
    elseif kind == "rumbler" then
        -- 럼블러: 빠른 걸음 고정 (speedType 2). 스프린터(1)로 두면 추격 중 스스로 넘어지는 판정과 공격 때 플레이어
        -- 감속이 붙는다. 구르기 속도는 구르기 노드가 정한다. 양팔이 없고 얼굴이 뭉개져 물지 못한다.
        zombie:doFastShambler()
        zombie:setNoTeeth(true)
    elseif kind == "cultist" then
        -- 컬티스트: 빠른 걸음 고정 (speedType 2, 12-25 사용자 결정). 직접 물지 않고 쥐를 부린다.
        -- 스킬은 서버(KnoxCultistServer.lua)가 정하고 KnoxVariants/cultist.lua 가 재생한다.
        zombie:doFastShambler()
        zombie:setNoTeeth(true)
    elseif kind == "scorpia" then
        -- 스콜피아: speedType 2 고정. 걷는 속도와 모양은 KnoxScorpia_Walk 노드가 정하므로 걸음 종류와 무관하다.
        -- 고정하는 이유는 로치와 같다: speedType 1 이 걸리면 추격 중 스스로 넘어지는 판정과 스프린터 울음이 붙는다.
        zombie:doFastShambler()
    end
    -- 체력은 분기 뒤에 일괄 적용한다.
    local hp = variantHealth(kind)
    if hp then zombie:setHealth(hp) end
    -- 옷 진단: 강령술 부활 특좀이 알몸으로 보이는 문제 추적용.
    --   wornItems 로 그리는 좀비(isUsingWornItems: 부활 플레이어 플래그·죽은척 출신)는 클라에
    --   wornItems 가 없으면 알몸이 된다(IsoZombie.java:4715, 4725).
    -- getItemVisuals() 는 wornItems 모드일 때 좀비 자신의 itemVisuals 를 wornItems 내용으로 덮어쓰므로
    -- (IsoZombie.java:4709~4720, WornItems.java:156) 그때는 부르지 않는다.
    local wornMode = zombie:isUsingWornItems()
    local nVis = "skip"
    if not wornMode then
        local iv = zombie:getItemVisuals()
        nVis = iv and iv:size()
    end
    print("[KVVariant] init " .. tostring(kind)
        .. " hp=" .. tostring(hp or zombie:getHealth())
        .. " zid=" .. tostring(zombie:getOnlineID())
        .. " outfit=" .. tostring(zombie:getOutfitName())
        .. " pid=" .. tostring(zombie:getPersistentOutfitID())
        .. " visuals=" .. tostring(nVis)
        .. " dressed=" .. tostring(zombie:isPersistentOutfitInit())
        .. " wornMode=" .. tostring(wornMode)
        .. " rp=" .. tostring(zombie:isReanimatedPlayer())
        .. " noTeeth=" .. tostring(zombie:isNoTeeth())
        .. " walk=" .. tostring(zombie:getWalkType()) .. " speedType=" .. tostring(zombie:getSpeedType())
        .. " noTrip=" .. tostring(NO_TRIP_KIND[kind] == true))
    zombie:setVariable("KVVariantInit", true)
end

-- ── 외부 모드 스탯 덮어쓰기 감시 ─────────────────────────────────────────────
-- 좀비 랜덤화 모드들(BLTRandomZombies 등)은 셀 전체를 훑으며 makeInactive
-- (true/false) 또는 toggleCrawling()으로 DoZombieStats()를 강제 호출한다
-- (B42: IsoZombie.makeInactive / toggleCrawling). DoZombieStats()는 speedType 기준으로 walkType을
-- 무조건 재생성하므로, 이 모드가 준
-- sprintN 걸음이 통째로 날아간다. KVVariantInit은 애님
-- 변수라 이때 그대로 남아 재적용이 안 걸리고, 결과적으로 특좀이 소환 몇 초 뒤
-- 일반좀비처럼 행동하게 된다.
--
-- 알려진 모드(RZ, BLT)는 KnoxCompatRandomZombies.lua에서 원천 차단하므로
-- 여기까지 오지 않는다. 이 함수는 그 차단이 실패했을 때를 위한 최후 방어선이다
-- (모드 업데이트로 내부 구조가 바뀌어 스킵 캐시 키가 달라진 경우, 또는 아직
-- 모르는 제3의 좀비 랜덤화 모드). 상태가 어긋나면 초기화 가드를 풀어 다음
-- 틱에 재적용시킨다. 이런 모드들은 좀비 1마리를 사이클당 1회만 건드리므로
-- 재적용이 항상 마지막 쓰기가 된다. 다만 "덮어씀 -> 다음 틱 복구" 순서라
-- 한 틱짜리 깜빡임이 생기므로, 정상 경로는 어디까지나 원천 차단 쪽이다.
--
-- 비용은 특좀 1마리당 문자열 조회 1회. 판별 대상이 아닌 일반좀비는 applyVariant
-- 상단 kind 검사에서 이미 걸러져 여기까지 오지 않는다.
--
-- 체력 스냅샷은 modData가 아니라 클라 로컬 테이블에 둔다. modData는 B41의
-- IsoZombie 객체 풀 재활용 때 그대로 딸려와, 죽기 직전 체력이 새 좀비에게
-- 적용되는 사고를 낸다(호드매니저 둔갑 버그와 동일 원인). OnZombieDead에서
-- 항목을 지워 onlineID 재사용에도 오염되지 않게 한다.
local _hpSnap = {}
-- 밴시는 12-07 부터 뛰는 좀비(initVariant doSprinter)인데 여기서 빠져 있었다 (12-09 추가)
local SPRINT_KIND = { brute = true, tracer = true, sprinter = true, banshee = true }
-- 빠른 걸음이어야 하는 종류: walkType 이 숫자만("1"~"5")이어야 한다 (sprint*/slow* 면 덮어써진 것)
local FAST_KIND = { slammer = true, roach = true, rumbler = true, cultist = true, scorpia = true }

local function guardStats(zombie, kind)
    if not zombie:getVariableBoolean("KVVariantInit") then return end
    local zid = zkey(zombie)
    local reason = nil

    -- ① 걸음타입: sprint 계열이어야 할 종류가 다른 값으로 재생성됨
    if SPRINT_KIND[kind] then
        local wt = zombie:getVariableString("zombiewalktype")
        if not (wt and string.sub(wt, 1, 6) == "sprint") then
            reason = "walkType=" .. tostring(wt)
        elseif zombie:getSpeedType() ~= 1 then
            -- 걸음은 뛰는데 speedType 이 풀림 (setWalkType 만 하는 외부 모드)
            reason = "speedType=" .. tostring(zombie:getSpeedType())
        end
    elseif FAST_KIND[kind] then
        local wt = zombie:getVariableString("zombiewalktype")
        if not wt or string.sub(wt, 1, 6) == "sprint" or string.sub(wt, 1, 4) == "slow" then
            reason = "walkType=" .. tostring(wt)
        end
    end

    -- ② 크롤: 로치가 아닌데 정당한 사유 없이 기고 있음(크롤러 버킷 배정).
    --    다리 부러짐/넉다운 등 정상 크롤과 싸우지 않도록 바닐라와 동일한
    --    조건일 때만 되돌린다.
    --    스콜피아는 다리를 못 쓰게 되면 계속 긴다 (canWalk=false. 외부 모드의 toggleCrawling 은 canWalk 를 안 건드린다).
    if not reason and kind ~= "roach" and not (kind == "scorpia" and not zombie:isCanWalk()) and zombie:isCrawling()
        and not zombie:isKnockedDown() and zombie:getCrawlerType() == 0
        and not zombie:wasFakeDead() then
        zombie:toggleCrawling()
        zombie:setCanWalk(true)
        reason = "forced-crawl"
    end

    -- ③ 체력: 마지막 정상 스냅샷보다 높아짐. 체력은 피해로만 내려가므로
    --    올라갔다면 외부에서 setHealth한 것이 확실하다(오탐 없음).
    local last = _hpSnap[zid]
    if not reason and last and zombie:getHealth() > last + 0.01 then
        reason = "health=" .. tostring(zombie:getHealth()) .. " expected<=" .. tostring(last)
        zombie:setHealth(last)
    end

    if not reason then
        _hpSnap[zid] = zombie:getHealth()           -- 정상 구간에서만 갱신
        return
    end

    print("[KVVariant] stats overwritten by another mod - reasserting kind="
        .. tostring(kind) .. " " .. reason
        .. " zid=" .. tostring(zombie:getOnlineID()))
    zombie:setVariable("KVVariantInit", false)
end

-- 외부 기능의 정당한 회복 통로 [public name: .restoreHealth]
-- guardStats ③은 "체력이 스냅샷보다 오르면 타 모드의 덮어쓰기"로 보고 되돌린다.
-- 다른 모드가 의도적으로 체력을 올리는 경우엔
-- 스냅샷을 같은 값으로 함께 갱신해야 guardStats와 싸우지 않는다.
function _a.restoreHealth(zombie, hp)
    if not zombie or not hp then return end
    zombie:setHealth(hp)
    _hpSnap[zkey(zombie)] = hp
end
RUMB.restoreHealth = _a.restoreHealth

-- ── 밴시: 비명·포효·느린 달리기 ─────────────────────────────────────────────
-- client/KnoxVariants/banshee.lua 로 옮겼다 (2026-12-07). 규칙은 shared/KnoxBanshee.lua 머리 주석.

-- ── 브루트: 넉다운 면역 + 밀치기 (keepstand + Push 이식) ─────────────────────
-- attackFromWindowsLunge는 플레이어 객체를 직접 밀쳐내므로 로컬 플레이어에게만
-- 적용.
-- B42 동물(IsoAnimal)은 IsoPlayer 를 상속하지만 무들이 없어(getMoodles()==nil)
-- attackFromWindowsLunge 안에서 NPE 가 난다. 곰 등 동물이 타깃이면 제외한다.
local function isLungeTarget(target)
    return target ~= nil and instanceof(target, "IsoPlayer")
        and not instanceof(target, "IsoAnimal") and target:isLocalPlayer()
        and not target:isZombiesDontAttack()   -- 어드민 "좀비가 공격하지 않음"
end

local function updateBrute(zombie)
    zombie:setKnockedDown(false)
    if zombie:isAttacking() then
        local target = zombie:getTarget()
        if isLungeTarget(target) then
            target:attackFromWindowsLunge(zombie)
        end
    end
end

-- ── 트레이서: 밀치면 넘어지되 바로 일어난다 (12-05) ──────────────────────────
-- 브루트의 "안 넘어짐"과 겹치지 않게 트레이서는 밀치기에 넘어진다. 대신 누워 있는 시간을
-- 줄이고 전용 기상 클립(getup-fromOnBack/TRGetUpBack.xml, 1.7배속)으로 바로 일어난다.
-- 기상 클립이 등이 바닥인 자세에서 시작하므로 엔진 판정(맞은 방향에 따라 앞/뒤) 대신
-- 다음 틱에 knockDown(false) 로 항상 뒤로 넘어뜨린다. 무기 피격 넉다운 면역은 그대로.
-- state[zkey] = { zombie, t = 밀친 시각(ms), phase = 1 대기 / 2 넘어지는 중, lie = 눕는 시간 적용 여부 }
-- LIE: 바닥에 눕는 시간(30fps 틱. 바닐라는 30~90). 0 = 등이 닿자마자 기상. HOLD_MS: 상태 최대 유지 시간.
--
-- 뒤에서 밀친 경우(12-05 추가): 넘어뜨리지 않고 앞으로 굴러서 바로 일어선다.
-- hitreaction/TRShoveRoll.xml (클립 TR_WallRun_Roll, 1.7배속, 루트모션 약 1.5타일 전진).
-- 엔진은 밀치는 순간 좀비를 staggerback 상태로 넣는데 거기서 hitreaction 으로 가는 전이가 없다.
-- 그래서 다음 틱에 비틀거림 타이머를 0 으로 만들어 idle 로 빼고(staggerback/to_idle),
-- hitreaction 변수를 넣어 idle -> hitreaction(idle/to_hitreaction: hashitreaction)으로 넘긴다.
-- 뒤 판정은 엔진과 같은 attacker:isBehind(zombie) (좀비 정면 기준 뒤쪽 약 53도 원뿔).
-- phase 3 = 구르는 중. 노드가 85% 지점에서 TRShoveRoll=false 를 쏘면 재주입을 멈춘다
-- (그 뒤 hitreaction 은 ZombieHitReactionState.exit 가 비운다).
-- ROLL_MS: 클립 1.40초 / 1.7배속 = 약 824ms. XML 의 배속을 바꾸면 같이 바꿀 것. ROLL_SLACK_MS: 노드 진입 지연 여유.
local trShove = { LIE = 0, HOLD_MS = 6000, ROLL_MS = 824, ROLL_SLACK_MS = 500, state = {} }

local function trShoveRollEnd(zombie, k, st, why)
    trShove.state[k] = nil
    zombie:setVariable("TRShoveRoll", false)
    -- 정상 종료(done)는 노드가 재생 중이라 엔진이 상태를 나가며 hitreaction 을 비운다.
    -- 그 외에는 노드에 못 들어갔을 수 있으니 남은 값을 직접 지운다.
    if why ~= "done" and zombie:isVariable("hitreaction", "TRShoveRoll") then
        zombie:setVariable("hitreaction", "")
    end
    -- st.land = 자연 낙하 착지 구르기(trFall 이 건다). 같은 노드·같은 처리, 로그 이름만 다르다
    print("[Tracer] " .. (st.land and "land" or "shove") .. " roll end (" .. why .. ") zid=" .. tostring(zombie:getOnlineID())
        .. " ms=" .. tostring(getTimestampMs() - st.r0)
        .. " played=" .. tostring(st.played == true)
        .. " at " .. string.format("%.2f,%.2f", zombie:getX(), zombie:getY()))
end

-- updateTracer 가 매 틱 호출. true 면 이번 틱 넉다운 해제(setKnockedDown(false))를 건너뛴다.
local function trShoveUpdate(zombie)
    local k = zkey(zombie)
    local st = trShove.state[k]
    if not st then return false end
    local now = getTimestampMs()
    if st.zombie ~= zombie or now - st.t > trShove.HOLD_MS then
        trShove.state[k] = nil
        return false
    end
    if st.phase == 1 and st.behind then
        local cs = zombie:getCurrentState()
        if cs == ClimbOverFenceState.instance() or cs == ClimbThroughWindowState.instance() then
            -- 담장/창문을 넘는 중에는 구르기 노드로 못 넘긴다 -> 기존 넘어짐 처리로
            st.behind = false
            print("[Tracer] shove roll skipped (climbing) zid=" .. tostring(zombie:getOnlineID()))
        else
            st.phase = 3
            st.r0 = now
            zombie:setVariable("TRShoveRoll", true)
            print("[Tracer] shove roll start zid=" .. tostring(zombie:getOnlineID())
                .. " stagger=" .. tostring(zombie:isStaggerBack())
                .. " at " .. string.format("%.2f,%.2f", zombie:getX(), zombie:getY())
                .. " dir=" .. string.format("%.2f,%.2f", st.fx, st.fy))
        end
    end
    if st.phase == 3 then
        local el = now - st.r0
        if not zombie:getVariableBoolean("TRShoveRoll") then
            trShoveRollEnd(zombie, k, st, "done")
            return false
        end
        if zombie:isOnFloor() then
            trShoveRollEnd(zombie, k, st, "on floor")
            return false
        end
        if el > trShove.ROLL_MS + trShove.ROLL_SLACK_MS then
            trShoveRollEnd(zombie, k, st, "timeout")
            return false
        end
        -- 비틀거림을 끊고 idle 로 뺀다. 엔진이 hitreaction 을 지워도 다음 틱에 다시 넣는다.
        if zombie:isStaggerBack() then zombie:setStaggerBack(false) end
        -- 상태 이름은 actiongroups 폴더명 그대로다(ZombieHitReactionState 는 Lua 에 노출돼 있지 않다)
        local sn = zombie:getCurrentActionContextStateName()
        if sn == "staggerback" and zombie:getStateEventDelayTimer() > 0 then
            zombie:setStateEventDelayTimer(0)
        end
        if not zombie:isVariable("hitreaction", "TRShoveRoll") then
            zombie:setVariable("hitreaction", "TRShoveRoll")
        end
        if not st.played and sn == "hitreaction" then
            st.played = true
            print("[Tracer] " .. (st.land and "land" or "shove") .. " roll playing zid=" .. tostring(zombie:getOnlineID())
                .. " delay_ms=" .. tostring(el))
        end
        -- 밀린 순간의 정면으로 계속 구른다(엔진이 공격자 쪽으로 돌리지 못하게).
        -- 길이 0 벡터를 넣으면 엔진이 예외를 던진다(IsoGameCharacter.setForwardDirection).
        if st.fx ~= 0 or st.fy ~= 0 then
            zombie:setForwardDirection(st.fx, st.fy)
        end
        return false
    end
    if st.phase == 1 then
        st.phase = 2
        zombie:setFallOnFront(false)
        zombie:knockDown(false)
        zombie:setPlayerAttackPosition("FRONT")
        print("[Tracer] shove knockdown zid=" .. tostring(zombie:getOnlineID()))
        return true
    end
    -- 일어난 뒤(바닥 아님 + 넉다운 풀림)면 끝낸다. 넘어지는 애님이 도는 동안은 1.2초 유예.
    if now - st.t > 1200 and not zombie:isOnFloor() and not zombie:isKnockedDown() then
        trShove.state[k] = nil
        print("[Tracer] shove recovered zid=" .. tostring(zombie:getOnlineID())
            .. " ms=" .. tostring(now - st.t))
        return false
    end
    return true
end

-- 바닥에 누운 동안에는 OnZombieUpdate 에 기대지 않고 OnTick 에서 눕는 시간을 줄인다.
Events.OnTick.Add(function()
    for k, st in pairs(trShove.state) do
        local z = st.zombie
        if z:isDead() or getTimestampMs() - st.t > trShove.HOLD_MS then
            trShove.state[k] = nil
        elseif st.phase == 2 and z:getCurrentActionContextStateName() == "onground" then
            -- ZombieOnGroundState.enter 가 타이머를 30~90 으로 잡으므로 onground 에 들어온 뒤에 줄여야 한다
            -- (넘어지는 클립 중간의 SetOnFloor 시점에 줄이면 enter 가 다시 덮는다).
            -- 밟히면 엔진이 타이머를 다시 늘리므로 한 번이 아니라 매 틱 확인한다.
            if z:getReanimateTimer() > trShove.LIE then
                z:setReanimateTimer(trShove.LIE)
            end
            if not st.lie then
                st.lie = true
                print("[Tracer] shove on floor, quick getup zid=" .. tostring(z:getOnlineID())
                    .. " ms=" .. tostring(getTimestampMs() - st.t))
            end
        end
    end
end)

-- 브루트·트레이서·슬래머·럼블러·컬티스트·스콜피아 밀치기 넉다운 면역.
-- 스콜피아(12-29): 정면에서 밀치면 반격, 그 밖의 방향은 넘어질 밀치기(크리티컬)일 때만 스파이크로 버틴다 (scorpia.onShove).
-- 컬티스트(12-26): 배니시를 못 쓸 때 밀쳐져도 비틀거리기만 한다. 무기 크리티컬은 cultist.lua 가 매 틱 해제한다.
-- 슬래머(12-09): 브루트처럼 밀치기에 넘어지지 않는다(비틀거림은 그대로). 크리티컬 끄기만 쓰고 브루트의
-- 매 틱 setKnockedDown(false) 는 안 쓴다: 돌진 충돌 넘어짐(slammer.lua knockDownNow -> z:knockDown)까지 지워지기 때문.
-- updateBrute/updateTracer 의 매 틱 setKnockedDown(false) 만으로는 막히지 않는 경우가 있다:
-- 밀치기 판정은 플레이어 postupdate 의 AttackCollisionCheck 애님 이벤트에서 즉시 Hit() 으로
-- 처리되고(CombatManager.attackCollisionCheck), hitConsequences 가 크리티컬이면
-- knockedDown=true 를 세운다(IsoZombie.java:4297). 같은 프레임에 좀비 postupdate 가 그 뒤에 돌면
-- OnZombieUpdate 로 지울 틈 없이 상태 전이가 bKnockedDown 을 읽어 넘어진다(목록 순서에 따라 가끔).
-- OnWeaponHitCharacter 는 hitConsequences 보다 먼저 같은 호출 안에서 발화하므로
-- (IsoGameCharacter.java:6794) 여기서 공격자의 크리티컬을 끄면 순서와 무관하게 막힌다.
-- 무기 크리티컬은 그대로 둔다: 추가 피해·머리 피격 확률까지 사라지기 때문.
-- 크리티컬은 공격자 플래그라 같은 밀치기에 함께 맞은 다음 좀비에도 꺼진 채 적용된다(영향 작음).
Events.OnWeaponHitCharacter.Add(function(attacker, target, _weapon, _damage)
    if not instanceof(target, "IsoZombie") then return end
    if not (attacker and instanceof(attacker, "IsoPlayer") and attacker:isLocalPlayer()) then return end
    if not attacker:isDoShove() then return end
    local kind = KnoxVariantId.kindOf(target)
    if kind ~= "brute" and kind ~= "tracer" and kind ~= "slammer" and kind ~= "rumbler" and kind ~= "cultist"
        and kind ~= "scorpia" then return end
    -- 엔진의 밀치기 넘어짐 판정 = 공격자 크리티컬(IsoZombie.hitConsequences: knockedDown = isCriticalHit ...).
    -- 밀치기 크리티컬 확률은 IsoPlayer.calculateCritChance: 기본 35% + 근력 레벨 x2 - 지침·과적·공포 무들, 뒤에서 치면 가산.
    local crit = attacker:isCriticalHit()
    if crit then
        attacker:setCriticalHit(false)
        print("[KVVariant] shove crit cancelled kind=" .. tostring(kind) .. " zid=" .. tostring(target:getOnlineID()))
    end
    if kind == "scorpia" then
        scorpia.onShove(target, attacker, crit)
        return
    end
    -- 트레이서(12-06 변경): 엔진이 넘어짐으로 판정한 밀치기(크리티컬)에서만 넘어짐/구르기를 건다.
    -- 엔진 넉다운 자체는 위에서 막고(방향이 맞은 쪽에 따라 갈리므로) 다음 틱에 직접 처리한다:
    -- 정면/옆이면 뒤로 넘어뜨리고, 뒤에서 밀쳤으면 앞으로 굴린다(trShoveUpdate).
    -- 크리티컬이 아니면 바닐라 비틀거림 그대로(staggerback/TRstagger_*.xml 이 1.8배속으로 재생).
    if kind == "tracer" and not target:isOnFloor() and not trShove.state[zkey(target)] then
        if crit then
            local fwd = target:getForwardDirection()
            trShove.state[zkey(target)] = { zombie = target, t = getTimestampMs(), phase = 1,
                behind = attacker:isBehind(target), fx = fwd:getX(), fy = fwd:getY() }
        else
            print("[Tracer] shove stagger only (no knockdown roll) zid=" .. tostring(target:getOnlineID())
                .. " behind=" .. tostring(attacker:isBehind(target)))
        end
    end
end)

-- ── 트레이서: 파쿠르 시스템 ─────────────────────────────────────────────────
-- 검증된 워크샵 모드 3종을 트레이서 전용으로 게이팅해 이식:
--   Vaulting Zombies      : 낮은담장/창문 클라임 애님을 볼트로 교체
--                           (climbfence·climbwindow TR* 노드, 여기선 Sprint 버전)
--   Stay Away From Windows: 충돌한 닫힌 창문 즉시 파괴 (OnObjectCollide)
--   ZombieClimbsWall      : 높은담장(FenceTypeHigh) 클라임 (hitreaction TR* 노드
--                           + anims_X/Zombie/TR_ClimbWall_*.X 에셋)
-- + DiveThroughWindows의 창문 볼트 트릭: 창문을 깬 직후 climbOverFence를 직접
--   호출하면 climbfence 스테이트가 창문 개구부를 '담장'처럼 취급해 볼트로
--   관통한다 (스테이트의 isIgnoreCollide가 시작-도착 스퀘어 간 충돌을 무시).
-- 파쿠르 실패는 전 구간 0%: climbfence/climbwindow outcome을 매 틱 success로
-- 강제하고(트립·런지 차단), 높은담장 클라임은 확률 굴림 없이 무조건 Success.

-- 이벤트 핸들러(OnObjectCollide 등)용 트레이서 판별. applyVariant 경로 밖에서도
-- 쓰이므로 modData 직조회 + 풀 재활용 스테일 가드(Zid 대조)를 그대로 적용.
-- 진단 로그 스위치: 콘솔에서 Tracer.Verbose = true 로 켜기 (기본 꺼짐).
-- trLog는 좀비별x메시지별 0.5초 스로틀 - 콘솔 잠김 방지.
Tracer = Tracer or {}
Tracer.Verbose = false
local trLogLast = {}
local function trLog(zombie, msg)
    if not Tracer.Verbose then return end
    local zid = zombie:getOnlineID()
    local now = getTimestampMs()
    local key = tostring(zid) .. msg
    if trLogLast[key] and now - trLogLast[key] < 500 then return end
    trLogLast[key] = now
    print("[Tracer] zid=" .. tostring(zid) .. " " .. msg)
end

-- 비틀거림 빠른 회복(12-06): 비틀거림은 애님이 아니라 엔진 타이머(StaggerBackState.enter 가 20~30틱으로 잡는
-- stateEventDelayTimer)가 끝나야 풀린다. 애님은 staggerback/TRstagger_*.xml 이 1.8배속으로 틀고,
-- 타이머는 여기서 상태에 들어온 첫 틱에 한 번 1/1.8 로 줄인다(RATE, XML 배속과 같이 바꿀 것). 넘어짐/구르기 처리 중(trShove.state)에는 건드리지 않는다.
local trStagger = { RATE = 1.8, seen = {} }
local function trStaggerUpdate(zombie)
    local k = zkey(zombie)
    if tostring(zombie:getCurrentActionContextStateName()) ~= "staggerback" then
        trStagger.seen[k] = nil
        return
    end
    if trStagger.seen[k] or trShove.state[k] then return end
    trStagger.seen[k] = true
    local t = zombie:getStateEventDelayTimer()
    if t > 0 then
        zombie:setStateEventDelayTimer(t / trStagger.RATE)
        print("[Tracer] stagger timer " .. string.format("%.1f->%.1f", t, t / trStagger.RATE)
            .. " zid=" .. tostring(zombie:getOnlineID()))
    end
end

local function isTracer(zombie)
    local md = zombie:getModData()
    return md["KVVariant"] == "tracer"
        and md["KVVariantZid"] == zombie:getOnlineID()
end

-- ── 트레이서: 높은담장 클라임 (ZombieClimbsWall 이식, 리키잉 버전) ──────────
-- ※핵심 교훈: 진행 판정을 hitreaction 문자열로 하면 안 된다. hitreaction은
--   MP 동기화 변수(NetworkVariables.HitReaction)인 데다 ZombieHitReactionState.
--   exit()가 ""로 강제 클리어할 수 있어서, 상태 키로 쓰면 지워지는 순간
--   TRClimbWallStarted=true만 영구 잔류하는 데드락에 빠진다 (담장 앞에서
--   '아직 넘는 중'처럼 굳는 증상). 원본 ZombieClimbsWall처럼 진행 판정은
--   Started 변수로만 하고, hitreaction은 매 틱 재주입해 자가복구시킨다.
-- 12-06 보강 (영상 15·18번):
--  1) 표적이 담장 건너편에 있을 때만 넘는다. 예전엔 전방 3타일 안에 높은 담장이 있기만 하면 직진을 강제해서,
--     같은 편에 선 플레이어를 두고 담장을 넘어갔다 넘어오기를 반복했다.
--  2) 두드리는 중에도 발동한다. 휘지 않은 담장은 표적이 있는 좀비에게 두드릴 대상이라
--     (IsoObject.getThumpableFor 의 BentFences 분기) 부딪히는 순간 thump 상태로 들어가 멈추고,
--     멈추면 충돌 프레임이 더 안 나와 예전 조건(isCollidedThisFrame)으로는 영영 발동하지 못했다.
--  3) 발동·건너뜀·종료 로그.
-- 12-31 보강 (사용자: 플레이어를 못 본 채 가다가 높은 철망을 만나면 맨손으로 두드리고 있다):
--  4) 표적이 없어도 넘는다. 엔진은 표적이 없어도 플레이어가 낸 소리에 끌려가는 좀비에게는 휘지 않은 담장을
--     두드릴 대상으로 준다 (IsoObject.getThumpableFor: getTarget() ~= nil 또는 isRespondingToPlayerSound()).
--     여기는 표적이 있을 때만 봐서 그 좀비는 넘지 않고 바닐라 두드리기를 했다. 이제 두드리는 중이면 표적이 없어도
--     좀비가 선 쪽에서 반대쪽으로 넘고, 가던 소리 자리(trFence.goal)로 다시 간다 (trLeapUpdate).
--     문 밀기·낮은 물체 넘기(trPassTry)도 같은 규칙이다: 표적이 없으면 두드리는 중일 때만 한다.
--  5) 모서리 조각(fencing_01_60·68·84, 나무 12·42·75)은 북·서 두 변을 다 가져 방향을 못 읽었다. 좀비가 선 자리로 고른다 (trFence.edgeOf).
--  6) 담장 바로 뒤 칸이 막힌 자리에서는 예전 넘기 동작(ClimbWall)으로 넘기지 않는다. 그 칸 안에 내려놓아 끼였다
--     (12-31 로그 zid 2899: 12547,4368 에서 두 번 끼이고 12초 뒤 그 자리에서 죽음). 거기서는 바닐라대로 두드린다.
local trFence = { log = {}, active = {}, goal = {} }

local function trFenceLog(zombie, k, what)
    local now = getTimestampMs()
    local key = tostring(k) .. what
    local last = trFence.log[key]
    if last and now - last < 2000 then return end
    trFence.log[key] = now
    print("[Tracer] highfence " .. what .. " zid=" .. tostring(zombie:getOnlineID()))
end

-- 담장이 그 칸의 어느 변에 있는지. "N" / "W" / nil(못 읽음)
function trFence.edgeOf(zombie, object, properties)
    local n = properties:has(IsoFlagType.TallHoppableN) or properties:has(IsoFlagType.WallN)
        or properties:has(IsoFlagType.WallNTrans) or properties:has(IsoFlagType.collideN)
    local w = properties:has(IsoFlagType.TallHoppableW) or properties:has(IsoFlagType.WallW)
        or properties:has(IsoFlagType.WallWTrans) or properties:has(IsoFlagType.collideW)
    if n and w then
        -- 모서리 조각: 좀비가 그 칸의 북쪽에 있으면 북쪽 변, 서쪽에 있으면 서쪽 변, 칸 안이면 보는 쪽
        local sq = object:getSquare()
        if not sq then return nil end
        local north, west = zombie:getY() < sq:getY(), zombie:getX() < sq:getX()
        if north and west then return nil end
        if north then return "N" end
        if west then return "W" end
        local f = zombie:getForwardDirection()
        if math.abs(f:getY()) >= math.abs(f:getX()) then return "N" end
        return "W"
    end
    if n then return "N" end
    if w then return "W" end
    return nil
end

-- 표적 없이 소리 쪽으로 가던 중이면 그 자리. 넘거나 밀고 지나간 뒤 다시 그리로 보낸다 (trLeapUpdate). 아니면 nil
function trFence.soundGoal(zombie)
    local pfb = zombie:getPathFindBehavior2()
    if pfb and pfb:isGoalSound() then
        return { x = math.floor(pfb:getTargetX()), y = math.floor(pfb:getTargetY()), z = math.floor(pfb:getTargetZ()) }
    end
    return nil
end

-- 담장 기준으로 좀비와 표적이 어느 편인지. "opposite" / "same" / "unknown"(담장 방향을 못 읽음)
-- 표적이 없으면: 두드리는 중일 때만 넘을 담장으로 본다 (소리에 끌려가다 막힌 것)
local function trFenceSide(zombie, target, object, properties, thumping)
    if not target then return thumping and "opposite" or "same" end
    if math.floor(target:getZ()) ~= math.floor(zombie:getZ()) then return "same" end
    local sq = object:getSquare()
    if not sq then return "unknown" end
    local edge = trFence.edgeOf(zombie, object, properties)
    if not edge then return "unknown" end
    local n = edge == "N"
    local zs, ts
    if n then
        zs, ts = zombie:getY() >= sq:getY(), target:getY() >= sq:getY()
    else
        zs, ts = zombie:getX() >= sq:getX(), target:getX() >= sq:getX()
    end
    if zs ~= ts then return "opposite" end
    return "same"
end

-- trPassStart 는 아래(문 밀기·물체 넘기 블록)에 정의된다. 높은 담장 넘기(12-10)가 같은 경로 방식을 쓰므로 미리 이름만 잡는다.
local trPassStartFwd = nil
-- 12-12: 3D 뷰어 확정 벽 오르기(1층 WallClimb1 / 2층 WallClimb2)도 trPass 경로 방식이라 정의가 아래에 있다. 이름만 먼저 잡는다.
local trClimbTryFwd = nil

-- 12-10: 높은 담장을 경로 방식(TR_WallVault)으로 넘을 수 있는지 보고 넘긴다. 시작했으면 true.
-- 담장 방향(북/서 변)을 읽어 담장 선·넘는 방향·좀비까지 거리를 구하고, 넘어간 쪽 2칸이 비어 있어야 한다
-- (경로가 담장 너머 약 1.6타일까지 가고 그동안 충돌을 끈다). 못 쓰면 false -> 예전 ClimbWall 애님으로.
local function trFenceVault(zombie, target, object, properties, via)
    if not trPassStartFwd then return false end
    local sq = object:getSquare()
    if not sq then return false end
    local edge = trFence.edgeOf(zombie, object, properties)
    if not edge then return false, "fence direction unknown" end
    local n = edge == "N"
    local line, pos, tpos, base, lat, dx, dy
    if n then
        line, pos, base, lat = sq:getY(), zombie:getY(), sq:getX(), zombie:getX()
        tpos = target and target:getY()
    else
        line, pos, base, lat = sq:getX(), zombie:getX(), sq:getY(), zombie:getY()
        tpos = target and target:getX()
    end
    -- 넘는 방향: 표적이 있으면 표적 쪽, 없으면 좀비가 선 쪽의 반대쪽
    local s = 1
    if tpos then
        if tpos < line then s = -1 end
    elseif pos >= line then
        s = -1
    end
    if n then dx, dy = 0, s else dx, dy = s, 0 end
    local dist = (line - pos) * s
    if dist < -0.05 then return false, "already past fence line" end
    if dist < 0 then dist = 0 end
    if lat < base + 0.2 then lat = base + 0.2 elseif lat > base + 0.8 then lat = base + 0.8 end
    -- 넘어간 쪽 2칸 확인
    local cell = getCell()
    local z = sq:getZ()
    local prev = nil
    for k = 1, 2 do
        local along
        if s > 0 then along = line + (k - 1) else along = line - k end
        local S
        if n then S = cell:getGridSquare(math.floor(lat), along, z) else S = cell:getGridSquare(along, math.floor(lat), z) end
        if not S or not S:TreatAsSolidFloor() or S:isSolid() or S:isSolidTrans() or S:HasStairs() then
            return false, "no room behind fence k=" .. tostring(k)
        end
        if prev and (prev:isWallTo(S) or prev:isWindowTo(S) or prev:isDoorTo(S)) then
            return false, "wall behind fence k=" .. tostring(k)
        end
        prev = S
    end
    local nearX, nearY
    if n then nearX, nearY = lat, line else nearX, nearY = line, lat end
    -- 표적 없이 소리 쪽으로 가던 중이면 넘은 뒤 그 자리로 다시 간다 (trLeapUpdate)
    local goal = nil
    if not target then goal = trFence.soundGoal(zombie) end
    trPassStartFwd(zombie, "WallVault", { nearX = nearX, nearY = nearY, dx = dx, dy = dy, dist = dist, goal = goal })
    print("[Tracer] highfence vault start zid=" .. tostring(zombie:getOnlineID()) .. " via=" .. via
        .. " target=" .. tostring(target ~= nil) .. " goal=" .. (goal and (tostring(goal.x) .. "," .. tostring(goal.y)) or "none")
        .. " fence=" .. tostring(sq:getX()) .. "," .. tostring(sq:getY()) .. " edge=" .. (n and "N" or "W")
        .. " dir=(" .. tostring(dx) .. "," .. tostring(dy) .. ") dist=" .. string.format("%.2f", dist))
    return true
end

-- 높은 담장 하나에 대한 처리. thumping = 지금 이 담장(또는 다른 높은 담장)을 두드리는 중
local function trFenceHandle(zombie, object, properties, thumping)
    local k = zkey(zombie)
    local target = zombie:getTarget()
    -- 표적이 없으면 이 클라가 맡은 좀비가 두드리는 중일 때만 다룬다
    if not target and (not thumping or (isClient() and zombie:isRemoteZombie())) then return end
    local side = trFenceSide(zombie, target, object, properties, thumping)
    if side == "same" then
        if thumping then
            -- 같은 편인데 담장을 두드리고 있다: 풀고 표적에게 가는 경로를 다시 잡는다
            zombie:setThumpTarget(nil)
            if target and instanceof(target, "IsoGameCharacter") then
                zombie:pathToCharacter(target)
                zombie:setVariable("bPathfind", true)
                zombie:setVariable("bMoving", false)
            end
            trFenceLog(zombie, k, "thump released (target on same side)")
        else
            trFenceLog(zombie, k, "skipped (target on same side)")
        end
        return
    end
    -- 경로탐색이 담장을 우회하지 않도록 직진 상태로 고정
    if zombie:getVariableBoolean("bPathfind")
        or not zombie:getVariableBoolean("bMoving") then
        zombie:setVariable("bPathfind", false)
        zombie:setVariable("bMoving", true)
    end
    if not zombie:isFacingObject(object, 0.5) then
        zombie:faceThisObject(object)
    end
    if (thumping or zombie:isCollidedThisFrame())
        and zombie:isFacingObject(object, 0.5) then
        -- 12-10: 새 넘기 동작(경로 방식)을 먼저 시도하고, 못 쓰는 자리면 예전 ClimbWall 애님으로
        local started, why = trFenceVault(zombie, target, object, properties, thumping and "thump" or "collide")
        if started then return end
        if why and string.sub(why, 1, 24) == "no room behind fence k=1" then
            -- 담장 바로 뒤 칸이 막혔다: 예전 넘기 동작은 그 칸 안에 내려놓아 끼인다. 두드리던 것은 그대로 둔다 (바닐라 두드리기)
            trFenceLog(zombie, k, "not vaulted (landing square blocked), left to vanilla thump")
            return
        end
        if thumping then zombie:setThumpTarget(nil) end
        if why then trFenceLog(zombie, k, "vault fallback to climbwall: " .. why) end
        zombie:setVariable("hitreaction", "TRClimbWallReactionStart")
        trFence.active[k] = getTimestampMs()
        local sq = object:getSquare()
        print("[Tracer] highfence start zid=" .. tostring(zombie:getOnlineID())
            .. " via=" .. (thumping and "thump" or "collide") .. " side=" .. side
            .. " at=(" .. string.format("%.2f,%.2f", zombie:getX(), zombie:getY()) .. ")"
            .. " fence=" .. (sq and (tostring(sq:getX()) .. "," .. tostring(sq:getY())) or "?"))
    end
end

local function updateTracerWallClimb(zombie)
    -- 담장 볼트/창문 통과 스테이트 중에는 벽클라임 로직 전체 배제
    -- (해당 스테이트도 collidable을 만지므로 아래 정리 분기와 간섭 금지)
    local st = zombie:getCurrentState()
    if st == ClimbOverFenceState.instance()
        or st == ClimbThroughWindowState.instance() then
        return
    end

    -- 벽 클라임(z+1) 진행 중에는 높은담장 로직 배제 (상호 배타)
    if zombie:getVariableBoolean("TRWallUpActive") then
        return
    end

    -- [진행 구간] Start 애님 종료(Started=true) ~ Success 애님 종료
    if zombie:getVariableBoolean("TRClimbWallStarted") then
        zombie:setVariable("bPathfind", false)
        zombie:setVariable("bMoving", true)
        if zombie:isCollidable() then zombie:setCollidable(false) end
        -- 트레이서는 100% 성공: 굴림 없이 즉시 Success 노드 조건 재주입.
        -- 엔진이 hitreaction을 지워도 다음 틱에 복구된다.
        if not zombie:isVariable("hitreaction", "TRClimbWallReactionSuccess") then
            zombie:setVariable("hitreaction", "TRClimbWallReactionSuccess")
        end
        return
    end

    -- [정리 구간] Started=false인데 collidable이 꺼져 있으면 Success 애님이
    -- 방금 끝난 것 -> 관통 상태 복구 + hitreaction 잔여값 제거
    if not zombie:isCollidable() then
        zombie:setCollidable(true)
        if zombie:isVariable("hitreaction", "TRClimbWallReactionSuccess") then
            zombie:setVariable("hitreaction", nil)
        end
        local fk = zkey(zombie)
        if trFence.active[fk] then
            print("[Tracer] highfence end zid=" .. tostring(zombie:getOnlineID())
                .. " ms=" .. tostring(getTimestampMs() - trFence.active[fk])
                .. " at=(" .. string.format("%.2f,%.2f", zombie:getX(), zombie:getY()) .. ")")
            trFence.active[fk] = nil
        end
        return
    end

    -- [트리거 스캔] 전방 3타일 박스에서 FenceTypeHigh 탐색 -> 정면 응시 유도
    -- -> 충돌 프레임에 발동 (원본 ClimbWallFunction 이식). 이 지점은
    -- Started=false 확정 구간이므로 재트리거가 항상 열려 있다.
    if zombie:isOnFloor() or zombie:isStaggerBack() then return end
    local baseSq = zombie:getCurrentSquare()
    if not baseSq then return end

    -- 이미 높은 담장을 두드리고 있으면 스캔 없이 그 담장으로 판정한다
    local thumped = zombie:getThumpTarget()
    if thumped and instanceof(thumped, "IsoObject") then
        local tprops = thumped:getProperties()
        if tprops and tprops:has("FenceTypeHigh") then
            trFenceHandle(zombie, thumped, tprops, true)
            return
        end
    end
    -- 아래 스캔은 직진을 강제하므로 표적이 있을 때만 한다
    if not zombie:getTarget() then return end

    local fdx, fdy, countX, countY
    if zombie:getForwardDirection():getX() >= 0 then
        fdx, countX = math.ceil(zombie:getForwardDirection():getX()), 1
    else
        fdx, countX = math.floor(zombie:getForwardDirection():getX()), -1
    end
    if zombie:getForwardDirection():getY() >= 0 then
        fdy, countY = math.ceil(zombie:getForwardDirection():getY()), 1
    else
        fdy, countY = math.floor(zombie:getForwardDirection():getY()), -1
    end

    local cell = getCell()
    for x = 0, fdx + countX * 3, countX do
        for y = 0, fdy + countY * 3, countY do
            local square = cell:getGridSquare(baseSq:getX() + x, baseSq:getY() + y, baseSq:getZ())
            if square then
                local objects = square:getObjects()
                for i = 0, objects:size() - 1 do
                    local object = objects:get(i)
                    local properties = object:getProperties()
                    if properties and properties:has("FenceTypeHigh") then
                        trFenceHandle(zombie, object, properties, false)
                        return
                    end
                end
            end
        end
    end
end

-- ── 트레이서: 벽 클라임 - 한 층 위로 (ClimbWall 모드 포팅) ──────────────────
-- 원본(플레이어용)은 키 입력 -> TimedAction -> 텔레포트 구조지만 좀비에겐
-- TimedAction이 없으므로 검증된 hitreaction + Started-변수 패턴으로 재구성.
-- 판정 로직(전방 z+1 착지칸 유효성/상단 개방/모서리 플래그)은 원본
-- Climb.isClimbableWallInBounds를 그대로 이식.
-- 애님(12-05 교체): 벽 달려 오르기 TR_WallRun_Up(1.75배속, 클립 72% 지점에서 컷)
--   -> z+1 텔레포트 -> 착지 구르기 TR_WallRun_Roll(1.75배속, 블렌드 0). 전체 약 1.5초.
-- 텔레포트 프레임의 수평 점프를 없애려고 컷 직전(클립 54~72%) 좌표를 착지 칸
-- 가장자리 안쪽까지 미리 민다(trWallUpSlideTick). 그동안 좌표는 1층 벽 안쪽이라
-- 높은담장 클라임처럼 매 틱 충돌을 끈다. 텔레포트는 층만 올린다.
local function trWallUpBlockedW(square)
    if not square then return false end
    return square:has(IsoFlagType.collideW) or square:has(IsoFlagType.WindowW)
        or square:has(IsoFlagType.doorW) or square:has(IsoFlagType.HoppableW)
end
local function trWallUpBlockedN(square)
    if not square then return false end
    return square:has(IsoFlagType.collideN) or square:has(IsoFlagType.WindowN)
        or square:has(IsoFlagType.doorN) or square:has(IsoFlagType.HoppableN)
end

-- 클라임 중 텔레포트 실시간 감시 큐. 좀비가 hitreaction 상태인 동안
-- OnZombieUpdate가 멎으므로(IsoZombie:2096 배제 목록), 상태와 무관하게
-- 매 틱 도는 OnTick으로 TRWallUpDone(벽 클립 72% 지점 발화)을 잡아
-- 원본 ClimbWall과 동일한 미드애님 텔레포트를 수행한다.
local trWallUpQueue = {}

-- 선이동(슬라이드) 상태. 키 = zkey, 값 = { t0 = 시작 시각(ms), x0, y0 = 시작 좌표 }.
-- MS: 벽 클립 54%~72% 구간의 게임 시간 = 1.667초 x 0.18 / 1.75배속 = 약 171ms.
-- MARGIN: 착지점을 위층 칸 가장자리에서 얼마나 안쪽에 둘지(타일).
-- 12-06: 0.05 -> 0.3. 착지 칸 가장자리에 표적이 서 있으면 몸끼리 밀려 0.07칸만 물러나도
-- 다시 아래층으로 떨어져 오르기를 되풀이했다(영상 21번, 사다리 위 플레이어).
local trWallUpSlide = { MS = 171, MARGIN = 0.3, state = {} }

-- 피격/흐름 끊김으로 중단될 때: 밀던 좌표를 시작 지점으로 되돌린다
-- (안 되돌리면 좀비가 1층 벽 안쪽에 남는다).
local function trWallUpSlideCancel(zombie)
    local k = zkey(zombie)
    local st = trWallUpSlide.state[k]
    trWallUpSlide.state[k] = nil
    zombie:setVariable("TRWallUpSlide", false)
    if not st then return end
    zombie:setX(st.x0)
    zombie:setY(st.y0)
    print("[Tracer] wallup slide cancelled, restored zid=" .. tostring(zombie:getOnlineID())
        .. " to=(" .. tostring(st.x0) .. "," .. tostring(st.y0) .. ")")
end

-- 벽 클립이 TRWallUpSlide 를 세운 뒤 매 틱(OnZombieUpdate): 시작 좌표에서 착지점
-- (TRWallUpX/Y)까지 smoothstep 으로 민다. IsoZombie.update 가 이 이벤트 직전에
-- setCollidable(true) 를 때리므로 매 틱 다시 꺼야 같은 틱의 벽 충돌을 건너뛴다.
local function trWallUpSlideTick(zombie)
    if not zombie:getVariableBoolean("TRWallUpSlide") then return end
    local k = zkey(zombie)
    local st = trWallUpSlide.state[k]
    local now = getTimestampMs()
    if not st then
        st = { t0 = now, x0 = zombie:getX(), y0 = zombie:getY() }
        trWallUpSlide.state[k] = st
        print("[Tracer] wallup slide start zid=" .. tostring(zombie:getOnlineID())
            .. " from=(" .. tostring(st.x0) .. "," .. tostring(st.y0) .. ")")
    end
    local u = (now - st.t0) / trWallUpSlide.MS
    if u > 1 then u = 1 end
    local e = u * u * (3 - 2 * u)
    local tx = zombie:getVariableFloat("TRWallUpX", st.x0)
    local ty = zombie:getVariableFloat("TRWallUpY", st.y0)
    zombie:setCollidable(false)
    zombie:setX(st.x0 + (tx - st.x0) * e)
    zombie:setY(st.y0 + (ty - st.y0) * e)
end

local function trWallUpTeleport(zombie)
    zombie:setVariable("TRWallUpDone", false)
    zombie:setVariable("TRWallUpActive", false)
    zombie:setVariable("TRWallUpSlide", false)
    trWallUpSlide.state[zkey(zombie)] = nil
    local tx = zombie:getVariableFloat("TRWallUpX", zombie:getX())
    local ty = zombie:getVariableFloat("TRWallUpY", zombie:getY())
    local tz = zombie:getVariableFloat("TRWallUpZ", zombie:getZ())
    -- 선이동이 끝났으면 x,y 는 이미 착지점이다. 선이동을 놓친 경우에도 여기서 맞춘다.
    print("[Tracer] wallup teleport zid=" .. tostring(zombie:getOnlineID())
        .. " from=(" .. tostring(zombie:getX()) .. "," .. tostring(zombie:getY()) .. "," .. tostring(zombie:getZ())
        .. ") to=(" .. tostring(tx) .. "," .. tostring(ty) .. "," .. tostring(tz) .. ")")
    zombie:setX(tx)
    zombie:setY(ty)
    zombie:setZ(tz)
    -- setX/Y/Z 만으로는 z+1 상승이 다음 업데이트에 되돌려진다.
    -- IsoMovingObject.snapZToCurrentSquare(:1054)가 z를 current 스퀘어의
    -- z+0.99999 로 깎는데, current 는 아직 아래층 스퀘어이기 때문이다.
    -- setMovingSquareNow(:1967)는 movingSq 에 current 를 넘길 뿐이라 혼자서는
    -- 소용이 없다. 엔진도 IsoGameCharacter 생성자(:819~820)에서 current 를 먼저
    -- 잡고 setMovingSquareNow 를 부르는 순서다.
    local destSq = getCell():getGridSquare(math.floor(tx), math.floor(ty), math.floor(tz))
    if destSq then
        zombie:setCurrent(destSq)
        zombie:setMovingSquareNow()
    else
        trLog(zombie, "wallup: dest square is nil, current square left unchanged")
    end
end

Events.OnTick.Add(function()
    for zid, zombie in pairs(trWallUpQueue) do
        if zombie:isDead() or not zombie:getCurrentSquare()
            or not zombie:getVariableBoolean("TRWallUpActive") then
            -- 사망/피격중단/완료 후 잔여 엔트리 정리
            trWallUpQueue[zid] = nil
            trWallUpSlide.state[zid] = nil
        elseif zombie:getVariableBoolean("TRWallUpDone") then
            trWallUpTeleport(zombie)
            trWallUpQueue[zid] = nil
        end
    end
end)

local function updateTracerWallUp(zombie)
    local st = zombie:getCurrentState()
    if st == ClimbOverFenceState.instance()
        or st == ClimbThroughWindowState.instance() then
        return
    end
    -- 높은담장 관통 진행 중 배제 (상호 배타)
    if zombie:getVariableBoolean("TRClimbWallStarted")
        or not zombie:isCollidable() then
        return
    end

    -- [완료 폴백] 정상 경로는 OnTick 큐가 애님 30% 지점에 미드애님 텔레포트를
    -- 수행한다(위 trWallUpQueue 주석 참고). 이 분기는 OnTick이 어떤 이유로
    -- 놓쳤을 때의 안전망 - 상태 탈출 후 OnZombieUpdate가 재개되면 잡힌다.
    if zombie:getVariableBoolean("TRWallUpDone") then
        trWallUpTeleport(zombie)
        trWallUpQueue[zkey(zombie)] = nil
        if zombie:isVariable("hitreaction", "TRWallUpReactionStart")
            or zombie:isVariable("hitreaction", "TRWallUpReactionSuccess") then
            zombie:setVariable("hitreaction", nil)
        end
        return
    end

    -- [진행] 트리거(Started=true) ~ 구르기 애님 종료: 선이동 처리 + Success 재주입.
    -- 엔진이 hitreaction 을 지워도 다음 틱에 복구된다.
    if zombie:getVariableBoolean("TRWallUpStarted") then
        trWallUpSlideTick(zombie)
        if not zombie:isVariable("hitreaction", "TRWallUpReactionSuccess") then
            zombie:setVariable("hitreaction", "TRWallUpReactionSuccess")
        end
        return
    end

    -- [중단 감지] Active인데 Done/Started 모두 아님 = 벽 클립이 텔레포트 신호 없이
    -- 끝났거나 외부 요인으로 흐름이 끊김: 텔레포트 없이 중단 - 다음 충돌에 재트리거
    if zombie:getVariableBoolean("TRWallUpActive") then
        zombie:setVariable("TRWallUpActive", false)
        trWallUpSlideCancel(zombie)
        print("[Tracer] wallup aborted (flow broken) zid=" .. tostring(zombie:getOnlineID()))
        return
    end

    -- [트리거] 원본 Climb.OnPlayerUpdate + isClimbableWallInBounds 1:1 이식.
    -- (키 입력 -> 충돌 프레임으로 치환한 것 외에 판정 기하는 동일)
    if zombie:isOnFloor() or zombie:isStaggerBack() then return end
    local wallTarget = zombie:getTarget()
    if not wallTarget then return end
    -- 12-06: 표적이 위층에 있을 때만 벽을 오른다. 같은 층·아래층이면 돌아가거나 문·창문으로 간다.
    -- 예외(영상 15번): 표적이 사다리·밧줄을 타고 올라가는 중이면(ClimbState 가 isClimbing 을 켠다)
    -- 위층에 닿을 때까지 기다리지 않고 바로 오른다. 그동안 벽에 붙어 제자리 달리기만 하던 문제.
    local onLadder = false
    if math.floor(wallTarget:getZ()) <= math.floor(zombie:getZ()) then
        if not (instanceof(wallTarget, "IsoGameCharacter") and wallTarget:isClimbing()
            and wallTarget:getZ() >= zombie:getZ()) then return end
        onLadder = true
    end
    -- 12-12: 정면으로 벽에 다가오는 중이면 부딪히기 전(벽선 1.3타일 안)에 새 벽 오르기(경로 방식)를 시작한다.
    -- 클립의 도움닫기가 그 거리에 맞는 프레임부터 재생된다. 벽에 이미 붙었으면(1층) 아래 예전 흐름으로.
    if trClimbTryFwd and trClimbTryFwd(zombie, wallTarget) then return end
    if not zombie:isCollidedThisFrame() then return end
    local baseSq = zombie:getCurrentSquare()
    if not baseSq then return end
    if baseSq:HasStairs() then return end -- 원본: 계단 위 발동 금지
    -- 12-06: 떨어지는 중에는 발동하지 않는다. 위층 가장자리에서 떨어지며 벽에 스치면
    -- 공중에서 다시 발동해, 착지 구르기로 멀어진 뒤 벽으로 순간이동해 올라갔다.
    if zombie:isbFalling() or zombie:getZ() - baseSq:getZ() > 0.1 then return end
    if baseSq:getZ() >= 31 then return end -- B42 최상층 한계 (IsoCell.maxHeight=32 -> z 0..31)

    -- 원본과 동일: float 전방 0.5 지점으로 목표칸 산출 (4방향 스냅 없음)
    local fwd = zombie:getForwardDirection()
    local forwardX = zombie:getX() + fwd:getX() * 0.5
    local forwardY = zombie:getY() + fwd:getY() * 0.5
    local cell = getCell()
    local target = cell:getGridSquare(forwardX, forwardY, baseSq:getZ() + 1)
    if not target then
        trLog(zombie, "wallup: no target square z+1")
        return
    end
    if not target:TreatAsSolidFloor() then
        trLog(zombie, "wallup: target no solid floor")
        return
    end
    if target:isSolidTrans() or target:isSolid() or target:HasStairs() then
        trLog(zombie, "wallup: target occupied/stairs")
        return
    end
    local sx, sy = baseSq:getX(), baseSq:getY()
    local tx, ty = target:getX(), target:getY()
    if sx == tx and sy == ty then return end -- 같은 수직선상 (원본 동일)
    local up = cell:getGridSquare(sx, sy, baseSq:getZ() + 1)
    if up and (up:TreatAsSolidFloor() or up:isSolid() or up:isSolidTrans()) then
        trLog(zombie, "wallup: blocked overhead")
        return
    end

    -- 방향별 모서리 차단 플래그 (원본 분기 구조 그대로).
    -- ※대각 접근(X,Y 둘 다 다름)은 두 분기 어디에도 안 걸려 canClimb=true
    -- 초기값 그대로 통과한다 - 원본의 동작을 의도적으로 보존. 플레이어가
    -- 2층 울타리(Hoppable) 가장자리도 각도만 틀면 타고 오르는 이유가 이
    -- 루프홀이며, "원본과 100% 동일" 요구사항의 핵심.
    local canClimb = true
    if ty == sy then
        if tx > sx then
            canClimb = not trWallUpBlockedW(target)
        elseif tx < sx then
            canClimb = not up or not trWallUpBlockedW(up)
        else
            canClimb = false
        end
    elseif tx == sx then
        if ty > sy then
            canClimb = not trWallUpBlockedN(target)
        elseif ty < sy then
            canClimb = not up or not trWallUpBlockedN(up)
        else
            canClimb = false
        end
    end
    if not canClimb then
        trLog(zombie, "wallup: edge flag blocked")
        return
    end

    -- 착지점: 정면(동서남북) 접근이면 넘는 축만 착지 칸 가장자리에서 MARGIN 안쪽으로
    -- 잡고 다른 축은 현재 좌표를 유지한다(벽까지 실제 거리가 얼마든 항상 착지 칸 안).
    -- 대각 접근(위 루프홀)은 원본대로 float 전방 0.5 지점.
    local landX, landY = forwardX, forwardY
    if ty == sy then
        landY = zombie:getY()
        if tx > sx then
            landX = tx + trWallUpSlide.MARGIN
        else
            landX = tx + 1 - trWallUpSlide.MARGIN
        end
    elseif tx == sx then
        landX = zombie:getX()
        if ty > sy then
            landY = ty + trWallUpSlide.MARGIN
        else
            landY = ty + 1 - trWallUpSlide.MARGIN
        end
    end

    -- 발동: Started 를 같이 세워 벽 달리기 노드(TRWallUpSuccess)로 바로 들어간다
    zombie:setVariable("TRWallUpX", landX)
    zombie:setVariable("TRWallUpY", landY)
    zombie:setVariable("TRWallUpZ", baseSq:getZ() + 1)
    zombie:setVariable("TRWallUpTop", false) -- 이전 클라임의 후반 페이즈 잔여값 리셋
    zombie:setVariable("TRWallUpSlide", false)
    zombie:setVariable("TRWallUpDone", false)
    trWallUpSlide.state[zkey(zombie)] = nil
    zombie:setVariable("TRWallUpActive", true)
    zombie:setVariable("TRWallUpStarted", true)
    zombie:setVariable("hitreaction", "TRWallUpReactionSuccess")
    trWallUpQueue[zkey(zombie)] = zombie
    print("[Tracer] wallup trigger zid=" .. tostring(zombie:getOnlineID())
        .. " from=(" .. tostring(zombie:getX()) .. "," .. tostring(zombie:getY()) .. "," .. tostring(baseSq:getZ())
        .. ") land=(" .. tostring(landX) .. "," .. tostring(landY) .. "," .. tostring(baseSq:getZ() + 1) .. ")"
        .. " ladder=" .. tostring(onLadder))
end

-- ── 트레이서: 창문 다이빙 (12-05) ───────────────────────────────────────────
-- 창문은 낮은담장과 다른 모션으로 넘는다: 머리부터 뛰어들어 굴러서 일어서는 TR_WindowDive
-- (도움닫기를 잘라낸 클립, 2.0배속, 창문 뒤로 약 2.7타일).
--   - 닫힌 창문을 깨고 넘는 경로: climbfence/TRwindowDive.xml
--   - 열린/깨진 창문을 지나는 경로: climbwindow/TRwindowDive.xml
-- 두 노드 모두 TRWindowDive=true 일 때만 선택된다. climb 상태에서는 엔진이 충돌 판정을 건너뛰어
-- (IsoMovingObject 의 ClimbOverFence/ClimbThroughWindow 조기 return) 벽이든 가구든 그대로 통과하므로,
-- 창문 뒤 TILES 칸이 비어 있을 때만 변수를 세운다. 막혀 있으면 기존 볼트(TRvault)로 넘는다.
-- state[zkey] = { zombie, t = 판정 시각(ms), armed = 다이빙 여부, seen = climb 상태 진입을 봤는지 }
local trWinDive = { TILES = 3, GRACE_MS = 400, state = {} }

-- 창문 뒤 레인 검사. (dx,dy) = 넘는 방향. 반환: 통과 여부, 막힌 이유
local function trWinDiveLane(zombie, dx, dy)
    local sq = zombie:getCurrentSquare()
    if not sq then return false, "no square" end
    local cell = getCell()
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    local prev = nil
    for k = 1, trWinDive.TILES do
        local S = cell:getGridSquare(x + dx * k, y + dy * k, z)
        if not S then return false, "no square k=" .. tostring(k) end
        if not S:TreatAsSolidFloor() then return false, "no floor k=" .. tostring(k) end
        if S:isSolid() or S:isSolidTrans() or S:HasStairs() then return false, "object k=" .. tostring(k) end
        -- 첫 칸과 지금 칸 사이는 창문 벽이라 검사하지 않는다
        if prev and prev:isBlockedTo(S) then return false, "wall before k=" .. tostring(k) end
        prev = S
    end
    return true, "clear"
end

local function trWinDiveDecide(zombie, dx, dy, src)
    local k = zkey(zombie)
    local ok, why = trWinDiveLane(zombie, dx, dy)
    zombie:setVariable("TRWindowDive", ok)
    trWinDive.state[k] = { zombie = zombie, t = getTimestampMs(), armed = ok, seen = (src == "window") }
    if ok then
        print("[Tracer] window dive armed src=" .. src .. " zid=" .. tostring(zombie:getOnlineID())
            .. " at " .. string.format("%.2f,%.2f", zombie:getX(), zombie:getY())
            .. " dir=(" .. tostring(dx) .. "," .. tostring(dy) .. ")")
    else
        print("[Tracer] window dive skipped src=" .. src .. " zid=" .. tostring(zombie:getOnlineID())
            .. " reason=" .. why .. " dir=(" .. tostring(dx) .. "," .. tostring(dy) .. ")")
    end
end

-- updateTracer 가 매 틱 호출. state = zombie:getCurrentState()
local function trWinDiveUpdate(zombie, state)
    local k = zkey(zombie)
    local st = trWinDive.state[k]
    if st and st.zombie ~= zombie then
        trWinDive.state[k] = nil
        st = nil
    end
    local climbing = state == ClimbOverFenceState.instance() or state == ClimbThroughWindowState.instance()
    if climbing then
        if st then
            st.seen = true
        elseif state == ClimbThroughWindowState.instance() then
            -- 열린/깨진 창문을 AI 경로로 넘기 시작한 첫 틱: 정면 주축 방향으로 레인을 본다
            local fwd = zombie:getForwardDirection()
            local fx, fy = fwd:getX(), fwd:getY()
            local dx, dy = 0, 0
            if math.abs(fx) >= math.abs(fy) then
                if fx > 0 then dx = 1 else dx = -1 end
            else
                if fy > 0 then dy = 1 else dy = -1 end
            end
            trWinDiveDecide(zombie, dx, dy, "window")
        end
        return
    end
    if not st then
        -- 상태 표 없이 변수만 남은 경우(재사용된 좀비 객체 등)
        if zombie:getVariableBoolean("TRWindowDive") then zombie:setVariable("TRWindowDive", false) end
        return
    end
    -- climb 상태를 거쳐 나왔거나, 발동했는데 상태에 못 들어간 채 유예가 지났으면 정리
    local now = getTimestampMs()
    if st.seen or now - st.t > trWinDive.GRACE_MS then
        trWinDive.state[k] = nil
        zombie:setVariable("TRWindowDive", false)
        if st.armed then
            print("[Tracer] window dive end zid=" .. tostring(zombie:getOnlineID())
                .. " entered=" .. tostring(st.seen == true) .. " ms=" .. tostring(now - st.t)
                .. " at " .. string.format("%.2f,%.2f", zombie:getX(), zombie:getY()))
        end
    end
end

-- ── 트레이서: 창문 즉시파괴 + 볼트 관통 ─────────────────────────────────────
-- Stay Away From Windows(충돌 즉시 파괴) + DiveThroughWindows(볼트 관통) 결합.
-- 닫힌 창문은 충돌 이벤트가 뜨는 순간 깨고, 같은 프레임에 climbOverFence를
-- 호출해 thump/climbwindow를 거치지 않고 바로 Sprint 볼트로 통과한다.
-- (열린/이미 깨진 창문은 충돌이 발생하지 않고 AI가 climbwindow 스테이트로
--  진입 -> climbwindow/TR* 노드가 같은 Sprint 볼트 애님을 재생.)
local function onTracerCollide(character, collider)
    if not instanceof(character, "IsoZombie") then return end
    if not instanceof(collider, "IsoWindow") then return end
    if not isTracer(character) then return end
    if character:getVariableBoolean("ClimbingFence") then return end -- 볼트 중 재트리거 방지
    if collider:isBarricaded() then return end   -- 바리케이드는 바닐라 thump에 위임

    if not collider:IsOpen() and not collider:isSmashed() then
        if collider:isInvincible() then return end
        collider:smashWindow()
        collider:update()
    end

    -- 창문의 부착 방향(N창/W창)과 좀비 위치로 클라임 방향을 산출해 담장 볼트
    -- 강제. climbOverFence는 목적지 walkable만 검사하는 제네릭 경로라 좀비에
    -- 안전하다 (ClimbOverWallState 하드캐스트 크래시 경로와 무관).
    local wsq = collider:getSquare()
    local zsq = character:getCurrentSquare()
    if not wsq or not zsq or wsq:getZ() ~= zsq:getZ() then return end
    local dir
    if collider:getNorth() then
        dir = (zsq:getY() >= wsq:getY()) and IsoDirections.N or IsoDirections.S
    else
        dir = (zsq:getX() >= wsq:getX()) and IsoDirections.W or IsoDirections.E
    end
    -- 창문 뒤가 비어 있으면 다이빙, 아니면 기존 볼트 (trWinDive)
    local ddx, ddy = 0, 0
    if dir == IsoDirections.N then ddy = -1 elseif dir == IsoDirections.S then ddy = 1
    elseif dir == IsoDirections.W then ddx = -1 else ddx = 1 end
    -- 상태에 들어가기 전 몇 틱 동안 충돌이 연달아 올 수 있다: 방금 판정했으면 다시 하지 않는다
    local wst = trWinDive.state[zkey(character)]
    if not (wst and wst.zombie == character and getTimestampMs() - wst.t < trWinDive.GRACE_MS) then
        trWinDiveDecide(character, ddx, ddy, "collide")
    end
    character:climbOverFence(dir)
end
Events.OnObjectCollide.Add(onTracerCollide)

-- ── 트레이서: 뛰어내리기 (1~2층 가장자리 -> 지면, 구르고 바로 일어남) (12-05) ──
-- Leap1/2(뚫린 가장자리)·RailLeap1/2(난간 있는 가장자리).
-- 원본과 같은 방식: 텔레포트 없이 매 틱 좀비 좌표를 클립의 경로 표(a = 가장자리까지 거리,
-- z = 지면 위 층수, 30fps) 위에 놓는다. 클립 재생 위치도 같은 진행도(TRLeapT)로 묶는다
-- (hitreaction/TRLeap_*.xml 의 m_TrackTimeToVariable).
-- 공중 유지: setbClimbing(true) 면 엔진이 낙하 처리를 건너뛴다(IsoGameCharacter.shouldBeFalling).
-- 그 상태에선 z 가 현재 칸 층 + 0.99999 이하로 잘리므로(IsoMovingObject.snapZToCurrentSquare)
-- 지나갈 공중 칸을 미리 만들어 둔다(원본 prepareVolume 과 같음).
-- 원본 클립 뒤쪽의 달려 나가는 구간은 쓰지 않고 구르고 일어서는 지점(cut)에서 끝낸다.
-- 발동: 표적이 아래층에 있고, 가장자리를 정면으로 보고 있고, 클립 시작 거리 안이고,
-- 착지 레인(공중 + 지면)이 비어 있을 때. 3층 이상이나 레인이 막힌 곳은 지금처럼 그냥 떨어진다.
local trLeapPaths = {
    Leap1 = { dur = 3.3333, takeoff = 0.0800, cut = 2.85,
        a = {
            0.5733,0.4860,0.3741,0.2428,0.1036,-0.0307,-0.1535,-0.2657,-0.3697,-0.4695,-0.5670,-0.6635,-0.7596,-0.8554,-0.9512,-1.0470,
            -1.1427,-1.2385,-1.3342,-1.4300,-1.5257,-1.6214,-1.7172,-1.8129,-1.9087,-2.0044,-2.1002,-2.1959,-2.2917,-2.3874,-2.4831,-2.5789,
            -2.6746,-2.7704,-2.8661,-2.9618,-3.0574,-3.1525,-3.2463,-3.3370,-3.4223,-3.4998,-3.5681,-3.6281,-3.6824,-3.7348,-3.7895,-3.8498,
            -3.9177,-3.9940,-4.0779,-4.1678,-4.2612,-4.3555,-4.4479,-4.5358,-4.6172,-4.6911,-4.7571,-4.8158,-4.8686,-4.9170,-4.9626,-5.0067,
            -5.0504,-5.0940,-5.1378,-5.1817,-5.2256,-5.2695,-5.3135,-5.3577,-5.4023,-5.4475,-5.4935,-5.5406,-5.5887,-5.6382,-5.6891,-5.7414,
            -5.7952,-5.8505,-5.9070,-5.9644,-6.0225,-6.0809,-6.1396,-6.1996,-6.2624,-6.3311,-6.4095,-6.5014,-6.6102,-6.7368,-6.8800,-7.0335,
            -7.1894,-7.3369,-7.4656,-7.5694,-7.6482 },
        z = {
            1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,
            1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,0.9998,0.9990,0.9958,0.9868,0.9684,0.9390,0.9004,0.8556,0.8064,
            0.7534,0.6969,0.6368,0.5732,0.5060,0.4353,0.3616,0.2860,0.2120,0.1443,0.0882,0.0467,0.0204,0.0069,0.0017,0.0003,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000 } },
    Leap2 = { dur = 3.6333, takeoff = 0.0734, cut = 3.15,
        a = {
            0.5733,0.4860,0.3741,0.2428,0.1036,-0.0307,-0.1535,-0.2657,-0.3697,-0.4695,-0.5670,-0.6635,-0.7596,-0.8554,-0.9512,-1.0470,
            -1.1427,-1.2385,-1.3342,-1.4300,-1.5257,-1.6214,-1.7172,-1.8129,-1.9087,-2.0044,-2.1002,-2.1959,-2.2917,-2.3874,-2.4831,-2.5789,
            -2.6746,-2.7704,-2.8661,-2.9619,-3.0576,-3.1534,-3.2491,-3.3448,-3.4406,-3.5363,-3.6321,-3.7278,-3.8236,-3.9192,-4.0145,-4.1087,
            -4.2006,-4.2881,-4.3690,-4.4419,-4.5068,-4.5657,-4.6218,-4.6789,-4.7404,-4.8090,-4.8855,-4.9695,-5.0593,-5.1528,-5.2471,-5.3394,
            -5.4273,-5.5088,-5.5826,-5.6486,-5.7074,-5.7601,-5.8085,-5.8541,-5.8983,-5.9419,-5.9856,-6.0294,-6.0733,-6.1172,-6.1611,-6.2050,
            -6.2492,-6.2938,-6.3390,-6.3851,-6.4321,-6.4803,-6.5297,-6.5806,-6.6330,-6.6868,-6.7420,-6.7985,-6.8560,-6.9140,-6.9724,-7.0312,
            -7.0911,-7.1539,-7.2226,-7.3010,-7.3930,-7.5017,-7.6284,-7.7715,-7.9251,-8.0810,-8.2285,-8.3572,-8.4610,-8.5397 },
        z = {
            2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,
            2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,1.9998,1.9990,1.9958,1.9868,1.9684,1.9390,1.9004,1.8556,1.8064,
            1.7534,1.6969,1.6368,1.5732,1.5060,1.4353,1.3610,1.2832,1.2018,1.1168,1.0284,0.9363,0.8407,0.7416,0.6390,0.5333,
            0.4259,0.3206,0.2233,0.1406,0.0770,0.0348,0.0122,0.0031,0.0005,0.0001,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000 } },
    RailLeap1 = { dur = 3.4667, takeoff = 0.0769, cut = 3.00,
        a = {
            1.5706,1.4834,1.3715,1.2401,1.1010,0.9667,0.8438,0.7317,0.6276,0.5279,0.4303,0.3338,0.2378,0.1419,0.0461,-0.0496,
            -0.1454,-0.2411,-0.3369,-0.4326,-0.5284,-0.6241,-0.7198,-0.8156,-0.9113,-1.0071,-1.1028,-1.1986,-1.2943,-1.3901,-1.4858,-1.5815,
            -1.6773,-1.7730,-1.8688,-1.9645,-2.0603,-2.1560,-2.2518,-2.3475,-2.4430,-2.5377,-2.6305,-2.7189,-2.7998,-2.8703,-2.9295,-2.9793,
            -3.0243,-3.0694,-3.1193,-3.1769,-3.2436,-3.3195,-3.4033,-3.4931,-3.5865,-3.6808,-3.7732,-3.8611,-3.9425,-4.0164,-4.0824,-4.1411,
            -4.1939,-4.2423,-4.2879,-4.3320,-4.3757,-4.4193,-4.4631,-4.5070,-4.5509,-4.5948,-4.6388,-4.6830,-4.7276,-4.7728,-4.8188,-4.8659,
            -4.9140,-4.9635,-5.0144,-5.0667,-5.1205,-5.1758,-5.2323,-5.2897,-5.3478,-5.4062,-5.4649,-5.5249,-5.5877,-5.6564,-5.7348,-5.8267,
            -5.9355,-6.0622,-6.2053,-6.3588,-6.5147,-6.6622,-6.7909,-6.8947,-6.9735 },
        z = {
            1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,
            1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,1.0000,0.9997,0.9982,0.9926,0.9784,
            0.9518,0.9128,0.8644,0.8101,0.7516,0.6893,0.6235,0.5541,0.4812,0.4049,0.3258,0.2461,0.1706,0.1059,0.0575,0.0265,
            0.0100,0.0029,0.0006,0.0001,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000 } },
    RailLeap2 = { dur = 3.7667, takeoff = 0.0708, cut = 3.30,
        a = {
            1.5706,1.4834,1.3715,1.2401,1.1010,0.9667,0.8438,0.7317,0.6276,0.5279,0.4303,0.3338,0.2378,0.1419,0.0461,-0.0496,
            -0.1454,-0.2411,-0.3369,-0.4326,-0.5284,-0.6241,-0.7198,-0.8156,-0.9113,-1.0071,-1.1028,-1.1986,-1.2943,-1.3901,-1.4858,-1.5815,
            -1.6773,-1.7730,-1.8688,-1.9645,-2.0603,-2.1560,-2.2518,-2.3475,-2.4433,-2.5390,-2.6347,-2.7305,-2.8262,-2.9220,-3.0177,-3.1135,
            -3.2092,-3.3047,-3.3995,-3.4923,-3.5810,-3.6622,-3.7333,-3.7933,-3.8441,-3.8898,-3.9356,-3.9859,-4.0437,-4.1106,-4.1865,-4.2702,
            -4.3601,-4.4535,-4.5478,-4.6402,-4.7281,-4.8095,-4.8834,-4.9494,-5.0081,-5.0609,-5.1093,-5.1549,-5.1990,-5.2427,-5.2863,-5.3301,
            -5.3740,-5.4179,-5.4618,-5.5058,-5.5500,-5.5946,-5.6398,-5.6858,-5.7329,-5.7810,-5.8305,-5.8814,-5.9337,-5.9875,-6.0428,-6.0993,
            -6.1567,-6.2148,-6.2732,-6.3319,-6.3918,-6.4547,-6.5234,-6.6017,-6.6937,-6.8025,-6.9291,-7.0723,-7.2258,-7.3817,-7.5292,-7.6579,
            -7.7617,-7.8405 },
        z = {
            2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,
            2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,2.0000,1.9997,1.9982,1.9926,1.9784,
            1.9518,1.9128,1.8644,1.8101,1.7516,1.6893,1.6235,1.5541,1.4812,1.4047,1.3247,1.2412,1.1540,1.0634,0.9692,0.8714,
            0.7701,0.6652,0.5570,0.4463,0.3359,0.2324,0.1445,0.0791,0.0372,0.0145,0.0045,0.0010,0.0002,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,
            0.0000,0.0000 } },
}

-- SPEED: 재생 배속. ALIGN: 정면 판정(전방 벡터의 주축 성분 하한). SLACK: 시작 거리 여유(타일).
-- CLIPS: start = 클립이 시작하는 가장자리 앞 거리, last = 검사할 레인 길이(가장자리 밖 칸 수).
-- LAND[층수] = 지면 검사를 시작하는 칸(원본 KJLC.LEAP 의 land).
local trLeap = {
    skipLog = {},
    SPEED = 1.75, ALIGN = 0.85, SLACK = 0.10,
    CLIPS = {
        Leap1     = { start = 0.57, last = 7 },
        Leap2     = { start = 0.57, last = 8 },
        RailLeap1 = { start = 1.57, last = 6 },
        RailLeap2 = { start = 1.57, last = 7 },
    },
    LAND = { 4, 5 },
    state = {},   -- [zkey] = 진행 중인 도약
    after = {},   -- [zkey] = 끝난 시각(ms). 직후 추격 재개용
}

-- 가장자리 종류: "open"(뚫림) / "rail"(낮은 난간) / nil(높은 울타리·벽·문·창문 = 발동 안 함).
-- 북·서 면 오브젝트는 자기 칸에, 남·동 면은 이웃 칸(O)에 있다.
local function trLeapEdge(sq, O, dx, dy)
    local owner, north = O, (dy ~= 0)
    if dx == -1 or dy == -1 then owner = sq end
    if owner then
        if north then
            if owner:getHoppable(true) or owner:has(IsoFlagType.HoppableN) then
                if owner:has(IsoFlagType.TallHoppableN) then return nil end
                return "rail"
            end
            if owner:has(IsoFlagType.collideN) or owner:has(IsoFlagType.WindowN) or owner:has(IsoFlagType.doorN) then
                return nil
            end
        else
            if owner:getHoppable(false) or owner:has(IsoFlagType.HoppableW) then
                if owner:has(IsoFlagType.TallHoppableW) then return nil end
                return "rail"
            end
            if owner:has(IsoFlagType.collideW) or owner:has(IsoFlagType.WindowW) or owner:has(IsoFlagType.doorW) then
                return nil
            end
        end
    end
    if O and (sq:isBlockedTo(O) or sq:isWallTo(O) or sq:isWindowTo(O) or sq:isDoorTo(O)) then return nil end
    return "open"
end

-- 착지 레인 검사(원본 checkLeap 의 뒤쪽 절반). n = 내려갈 층수.
local function trLeapLane(cell, x, y, z, dx, dy, n, last)
    local g = z - n
    for k = 1, last do
        for level = g + 1, z do
            local A = cell:getGridSquare(x + dx * k, y + dy * k, level)
            if A then
                if A:TreatAsSolidFloor() or A:isSolid() then return false end
                if k > 1 then
                    local P = cell:getGridSquare(x + dx * (k - 1), y + dy * (k - 1), level)
                    if P and P:isBlockedTo(A) then return false end
                end
            end
        end
    end
    local prev = nil
    for k = trLeap.LAND[n] - 1, last do
        local S = cell:getGridSquare(x + dx * k, y + dy * k, g)
        if not S or not S:TreatAsSolidFloor() then return false end
        if S:getRoom() ~= nil or S:has(IsoFlagType.water) then return false end
        if S:HasStairs() or S:isSolid() or S:isSolidTrans() or not S:isFree(false) then return false end
        if S:getVehicleContainer() ~= nil then return false end
        if prev and prev:isBlockedTo(S) then return false end
        prev = S
    end
    return true
end

-- 진행도 pct(클립 전체 길이 기준 0~1)의 경로 위치에 좀비를 놓는다.
local function trLeapPlace(zombie, st, pct)
    local P = st.P
    local n = #P.a
    local f = 1 + pct * (n - 1)
    local i = math.floor(f)
    local a, zf
    if i >= n then
        a, zf = P.a[n], P.z[n]
    else
        local u = f - i
        a = P.a[i] + (P.a[i + 1] - P.a[i]) * u
        zf = P.z[i] + (P.z[i + 1] - P.z[i]) * u
    end
    -- 클립은 가장자리에서 정해진 거리만큼 떨어진 곳에서 시작한다. 실제 거리와의 차이는
    -- 도약 지점(takeoff)까지 서서히 없앤다(원본 A:shifted).
    if pct < P.takeoff then a = a + st.shift * (1 - pct / P.takeoff) end
    local along = st.w - st.s * a
    local x, y
    if st.dx ~= 0 then x, y = along, st.lat else x, y = st.lat, along end
    local z = st.gz + zf
    zombie:setbClimbing(true)
    zombie:setbFalling(false)
    zombie:setFallTime(0)
    zombie:setLastFallSpeed(0)
    zombie:setCollidable(false)
    zombie:setX(x)
    zombie:setY(y)
    zombie:setZ(z)
    zombie:setLastX(x)
    zombie:setLastY(y)
    zombie:setLastZ(z)
    zombie:setForwardDirection(st.dx, st.dy)
end

local function trLeapEnd(zombie, st, why)
    local k = zkey(zombie)
    trLeap.state[k] = nil
    zombie:setbClimbing(false)
    zombie:setVariable("TRLeapActive", false)
    zombie:setVariable("TRLeapKind", "")
    if zombie:isVariable("hitreaction", "TRLeap") then
        zombie:setVariable("hitreaction", "")
    end
    -- 피격으로 끊긴 경우엔 피격 반응을 건드리지 않는다
    if why == "done" then
        zombie:reportEvent("ActiveAnimFinishing")
        trLeap.after[k] = getTimestampMs()
    end
    print("[Tracer] leap end (" .. why .. ") kind=" .. tostring(st.kind) .. " zid=" .. tostring(zombie:getOnlineID())
        .. " at=(" .. tostring(zombie:getX()) .. "," .. tostring(zombie:getY()) .. "," .. tostring(zombie:getZ())
        .. ") ms=" .. tostring(getTimestampMs() - st.t0))
end

-- 가장자리까지 왔는데 뛰어내리지 못한 이유(좀비·이유별 2초에 한 번)
local function trLeapSkip(zombie, reason, detail)
    local now = getTimestampMs()
    local key = tostring(zkey(zombie)) .. reason
    local last = trLeap.skipLog[key]
    if last and now - last < 2000 then return end
    trLeap.skipLog[key] = now
    print("[Tracer] leap skipped zid=" .. tostring(zombie:getOnlineID()) .. " reason=" .. reason .. " " .. tostring(detail or "")
        .. " at=(" .. string.format("%.2f,%.2f,%.0f", zombie:getX(), zombie:getY(), zombie:getZ()) .. ")")
end

local function trLeapTry(zombie)
    local target = zombie:getTarget()
    if not target then return false end
    local sq = zombie:getCurrentSquare()
    if not sq then return false end
    local z = sq:getZ()
    if z < 1 or math.floor(target:getZ()) >= z then return false end
    if zombie:isOnFloor() or trShove.state[zkey(zombie)] then return false end
    if zombie:getVariableBoolean("TRWallUpActive") or zombie:getVariableBoolean("TRWallUpStarted")
        or zombie:getVariableBoolean("TRClimbWallStarted") then return false end
    local state = zombie:getCurrentState()
    if state == ClimbOverFenceState.instance() or state == ClimbThroughWindowState.instance() then return false end
    if not sq:TreatAsSolidFloor() or sq:HasStairs() then return false end

    local fwd = zombie:getForwardDirection()
    local fx, fy = fwd:getX(), fwd:getY()
    local dx, dy = 0, 0
    if math.abs(fx) >= trLeap.ALIGN then
        if fx > 0 then dx = 1 else dx = -1 end
    elseif math.abs(fy) >= trLeap.ALIGN then
        if fy > 0 then dy = 1 else dy = -1 end
    else
        return false
    end
    -- 표적이 가장자리 바깥쪽에 있어야 한다
    if (target:getX() - zombie:getX()) * dx + (target:getY() - zombie:getY()) * dy <= 0 then return false end

    local cell = getCell()
    -- 가장자리 칸 후보: 지금 칸, 그리고 한 칸 앞(난간 클립은 가장자리 1.57타일 앞에서 시작한다)
    local esq = sq
    local O = cell:getGridSquare(esq:getX() + dx, esq:getY() + dy, z)
    if O and O:TreatAsSolidFloor() then
        if sq:isBlockedTo(O) or O:HasStairs() then return false end
        esq = O
        O = cell:getGridSquare(esq:getX() + dx, esq:getY() + dy, z)
        if O and O:TreatAsSolidFloor() then return false end
    end
    local edge = trLeapEdge(esq, O, dx, dy)
    if not edge then
        trLeapSkip(zombie, "edge blocked", "dir=" .. tostring(dx) .. "," .. tostring(dy))
        return false
    end

    local ex, ey = esq:getX(), esq:getY()
    local w, s, pos, base, lat
    if dx ~= 0 then
        s = dx
        if dx > 0 then w = ex + 1 else w = ex end
        pos, base, lat = zombie:getX(), ey, zombie:getY()
    else
        s = dy
        if dy > 0 then w = ey + 1 else w = ey end
        pos, base, lat = zombie:getY(), ex, zombie:getX()
    end
    local dist = (w - pos) * s
    if dist < 0 then return false end
    if lat < base + 0.25 then lat = base + 0.25 elseif lat > base + 0.75 then lat = base + 0.75 end

    local prefix = "Leap"
    if edge == "rail" then prefix = "RailLeap" end
    local maxN = 2
    if z < 2 then maxN = 1 end
    local inReach = false
    for n = 1, maxN do
        local kind = prefix .. n
        local C = trLeap.CLIPS[kind]
        if dist <= C.start + trLeap.SLACK then inReach = true end
        if dist <= C.start + trLeap.SLACK and trLeapLane(cell, ex, ey, z, dx, dy, n, C.last) then
            local P = trLeapPaths[kind]
            local g = z - n
            -- 지나갈 공중 칸 만들기 (로드된 청크 안에서만)
            for k = 1, C.last do
                for level = g + 1, z do
                    local ax, ay = ex + dx * k, ey + dy * k
                    if not cell:getGridSquare(ax, ay, level) and cell:getChunkForGridSquare(ax, ay, level) then
                        cell:createNewGridSquare(ax, ay, level, true)
                    end
                end
            end
            local st = { zombie = zombie, kind = kind, P = P, t0 = getTimestampMs(), w = w, s = s,
                dx = dx, dy = dy, lat = lat, gz = g, shift = dist - P.a[1], cutPct = P.cut / P.dur }
            trLeap.state[zkey(zombie)] = st
            zombie:setVariable("TRLeapKind", kind)
            zombie:setVariable("TRLeapT", 0)
            zombie:setVariable("TRLeapActive", true)
            zombie:setVariable("hitreaction", "TRLeap")
            trLeapPlace(zombie, st, 0)
            print("[Tracer] leap start kind=" .. kind .. " edge=" .. edge .. " zid=" .. tostring(zombie:getOnlineID())
                .. " from=(" .. tostring(zombie:getX()) .. "," .. tostring(zombie:getY()) .. "," .. tostring(z)
                .. ") dir=(" .. tostring(dx) .. "," .. tostring(dy) .. ") dist=" .. tostring(dist) .. " drop=" .. tostring(n))
            return true
        end
    end
    -- 건너뛴 이유를 나눈다: 아직 가장자리에서 멀다(다가가는 중이면 정상) / 거리는 됐는데 착지 자리가 막혔다
    local why = "too far from edge"
    if inReach then why = "landing lane blocked" end
    trLeapSkip(zombie, why, "edge=" .. edge .. " dist=" .. string.format("%.2f", dist) .. " maxDrop=" .. tostring(maxN)
        .. " dir=" .. tostring(dx) .. "," .. tostring(dy))
    return false
end

-- updateTracer 가 매 틱 호출. true 면 이번 틱은 도약이 좀비를 잡고 있다(다른 파쿠르 처리 생략).
local function trLeapUpdate(zombie)
    local k = zkey(zombie)
    local st = trLeap.state[k]
    if st and st.zombie ~= zombie then
        trLeap.state[k] = nil
        st = nil
    end
    if st then
        local pct = (getTimestampMs() - st.t0) / 1000 * trLeap.SPEED / st.P.dur
        if pct >= st.cutPct then
            trLeapPlace(zombie, st, st.cutPct)
            zombie:setZ(st.gz)
            zombie:setLastZ(st.gz)
            trLeapEnd(zombie, st, "done")
            return true
        end
        zombie:setVariable("TRLeapT", pct)
        if not zombie:isVariable("hitreaction", "TRLeap") then
            zombie:setVariable("hitreaction", "TRLeap")
        end
        trLeapPlace(zombie, st, pct)
        return true
    end
    if zombie:getVariableBoolean("TRLeapActive") then
        -- 상태 표 없이 변수만 남은 경우(재사용된 좀비 객체 등)
        zombie:setVariable("TRLeapActive", false)
        zombie:setbClimbing(false)
    end
    -- 도약 직후 0.6초: 애님이 idle 로 넘어가 멈춰 서면 추격을 다시 건다
    local endedAt = trLeap.after[k]
    if endedAt then
        if getTimestampMs() - endedAt > 600 then
            trLeap.after[k] = nil
            trFence.goal[k] = nil
        elseif tostring(zombie:getCurrentActionContextStateName()) == "idle" then
            local target = zombie:getTarget()
            local goal = trFence.goal[k]
            if target and instanceof(target, "IsoGameCharacter") then
                zombie:pathToCharacter(target)
                trLeap.after[k] = nil
                trFence.goal[k] = nil
            elseif goal then
                zombie:pathToSound(goal.x, goal.y, goal.z)
                trLeap.after[k] = nil
                trFence.goal[k] = nil
                print("[Tracer] pass done, back to sound zid=" .. tostring(zombie:getOnlineID())
                    .. " goal=" .. tostring(goal.x) .. "," .. tostring(goal.y))
            end
        end
        return false
    end
    return trLeapTry(zombie)
end

-- 안전망: OnZombieUpdate 가 끊겨도(좀비 가상화·사망 등) 공중에 묶인 채 남지 않게 한다.
Events.OnTick.Add(function()
    local now = getTimestampMs()
    for k, st in pairs(trLeap.state) do
        local limit = (st.P.cut / trLeap.SPEED + 1.5) * 1000
        if st.zombie:isDead() or now - st.t0 > limit then
            trLeap.state[k] = nil
            st.zombie:setbClimbing(false)
            st.zombie:setVariable("TRLeapActive", false)
            print("[Tracer] leap released by watchdog kind=" .. tostring(st.kind) .. " key=" .. tostring(k))
        end
    end
end)

-- 피격 시 클라임 강제 해제 (ZombieClimbsWall FixClimbHit 이식) - 애님이 끊겨도
-- collidable=false로 남아 영구 관통 상태가 되는 것을 차단.
Events.OnHitZombie.Add(function(zombie, attacker)
    -- 밀쳐져 구르는 중 무기에 맞음: 구르기를 끊고 엔진 피격 반응에 맡긴다.
    -- 구르는 중의 추가 밀치기는 무시한다(구르기를 끝까지 재생).
    local rollK = zkey(zombie)
    local rollSt = trShove.state[rollK]
    if rollSt and rollSt.zombie == zombie and rollSt.phase == 3
        and not (attacker and instanceof(attacker, "IsoPlayer") and attacker:isDoShove()) then
        trShoveRollEnd(zombie, rollK, rollSt, "hit")
    end
    -- 뛰어내리는 중 피격: 공중 유지를 풀어 그 자리에서 떨어지게 한다
    local leapSt = trLeap.state[zkey(zombie)]
    if leapSt and leapSt.zombie == zombie then
        trLeapEnd(zombie, leapSt, "hit")
    end
    -- hitreaction은 피격 순간 엔진이 먼저 지웠을 수 있으므로 Started도 함께 본다
    if zombie:getVariableBoolean("TRClimbWallStarted")
        or zombie:isVariable("hitreaction", "TRClimbWallReactionStart")
        or zombie:isVariable("hitreaction", "TRClimbWallReactionSuccess") then
        zombie:setCollidable(true)
        zombie:setVariable("TRClimbWallStarted", false)
        zombie:setVariable("hitreaction", nil)
    end
    -- 벽 클라임(z+1) 피격 중단: 텔레포트 없이 원위치 복귀
    if zombie:getVariableBoolean("TRWallUpActive")
        or zombie:getVariableBoolean("TRWallUpStarted") then
        -- 텔레포트 전(Active)에 맞았으면 선이동 좌표를 되돌린다. 텔레포트 뒤(구르기 중)
        -- 에는 선이동 상태가 이미 비어 있어 아무것도 안 한다.
        trWallUpSlideCancel(zombie)
        zombie:setVariable("TRWallUpActive", false)
        zombie:setVariable("TRWallUpStarted", false)
        zombie:setVariable("TRWallUpDone", false)
        zombie:setVariable("TRWallUpTop", false)
        if zombie:isVariable("hitreaction", "TRWallUpReactionStart")
            or zombie:isVariable("hitreaction", "TRWallUpReactionSuccess") then
            zombie:setVariable("hitreaction", nil)
        end
    end
end)

-- ── 트레이서: 낙하 무해화 (12-06) ────────────────────────────────────────────
-- 뛰어내리기(trLeap)가 발동하지 않은 자연 낙하에서 엔진 착지 판정(IsoZombie.handleLandingImpact)이
--   1) 낙하 피해를 주고(1층에 체력 약 0.4, 트레이서 체력 3)
--   2) 높은 낙하면 50% 확률로 죽은 척(setFakeDead)을 세우고 fallOnFront 를 켜며
--   3) 더 높으면 becomeCrawler + setCanWalk(false) 를 건다.
-- 2)는 착지 애님이 끝나면 falling -> onground 로 넘어가고(전이 조건 fallOnFront),
-- ZombieOnGroundState.enter 가 isFakeDead 이면 바로 die() 를 불러 "살아 있는 시체"가 된다.
-- 착지 판정과 그 전이 사이에는 착지 애님 길이만큼 틈이 있고 OnZombieUpdate 가 그동안 매 틱 도므로,
-- 낙하 중과 직후에 위 세 가지를 되돌린다. 무기 피해는 되돌리지 않는다(OnHitZombie 에서 기준 체력 갱신).
--
-- 죽은 척이 뽑힌 경우(12-06 영상 16번): 전이 falling/to_falldown-fakedead 는 조건이 bFakeDead 하나라
-- 착지한 바로 그 update 안에서 넘어가고, 그 뒤엔 플래그를 지워도 소용없다
-- (falldown-fakedead -> fakedead 는 ActiveAnimFinishing, FakeDeadZombieState.enter 가 setFakeDead(true)).
-- 빠져나오는 길은 fakedead/to_onground(bFakeDead false + bOnFloor) -> onground/to_getup-* 뿐이므로:
--   falldown-fakedead : ActiveAnimFinishing 을 보고해 쓰러지는 클립(Zombie_Death 0.8배속)을 건너뛴다
--   fakedead          : 매 틱 죽은 척을 지운다 -> onground 로 넘어간다
--   onground          : 기상 타이머(30~90틱)를 0 으로 눌러 바로 일어난다(밀치기 기상과 같은 방식)
-- 체력 복구는 restoreHealth 로 한다. setHealth 를 직접 부르면 guardStats ③이 "타 모드가 체력을 올렸다"로
-- 보고 되돌린 뒤 재초기화해서, 낙하 내내 복구와 되돌림이 매 틱 번갈아 돈다(영상 15번: 1.5초에 137회).
-- 착지 클립 끊기(12-06 영상 15번): 죽은 척이 안 뽑혀도 착지 클립(land_heavy = Zombie_FallLanding_HeavyFall 등)이
-- 끝까지 재생돼 2초쯤 엎어져 있었다. falling/to_idle 조건은 bFalling false + fallOnFront false + bLandAnimFinished 인데
-- bLandAnimFinished 는 클립 끝의 이벤트가 세운다. 착지 뒤 LAND_MS 가 지나면 이 변수를 직접 세워 바로 idle 로 보낸다.
-- (updateTracer 의 bHardFall 억제는 듣지 않는다: FallDamage.registerVariableCallbacks 가 bHardFall 을
--  엔진 계산값을 돌려주는 콜백 변수로 등록한다.)
--
-- 착지 구르기: ROLL_DROP 층 이상 떨어졌으면 착지하는 틱에
-- bLandAnimFinished 를 세워 idle 로 빼고, 뒤 밀치기 구르기와 같은 노드(hitreaction=TRShoveRoll,
-- 클립 TR_WallRun_Roll)를 건다. 재주입·종료 처리는 trShove 의 phase 3 을 그대로 쓴다.
-- 죽은 척이 뽑힌 착지는 엔진이 같은 틱에 falldown-fakedead 로 넘겨 버려서 구르기를 못 건다(눕고 바로 기상).
--
-- 낙하 속도 상한: 그래서 죽은 척이 아예 안 뽑히게 한다.
-- 엔진은 착지 속도로 낙하 등급을 매긴다(FallingConstants, 높이 환산): 0.35층 이상 = 낙하, 0.5층 이상 = 피해,
-- 1.5층 이상 = 죽은 척·엎어짐 후보. IsoZombie.handleLandingImpact 는 피해 등급(isDamagingFall)이 아니면
-- 통째로 건너뛴다. 낙하 속도는 IsoGameCharacter.updateFalling 이 lastFallSpeed 에 매 틱 쌓고,
-- setLastFallSpeed 가 공개돼 있다. 매 틱 FALL_VMAX 로 눌러 두면 착지 속도가 피해 문턱(약 2.24) 아래라
-- 피해·죽은 척·크롤러·착지 클립이 전부 안 생기고, 착지 구르기가 항상 걸린다.
-- FALL_VMAX 는 낙하 문턱(약 1.87)보다 커야 떨어지는 동안 falling 상태가 유지된다. 한 틱 가속분(30fps 에서 약 0.17)을
-- 더해도 2.24 를 넘지 않게 1.9. 부작용: 낙하 후반이 등속이라 높은 곳일수록 천천히 내려온다
-- (1.65층 기준 0.81초 -> 약 0.97초, 5층이면 약 1.4초 -> 2.7초).
-- 아래 피해 복구·죽은 척 탈출은 상한을 뚫는 경우(프레임 급락 등)의 안전망으로 남긴다.
local trFall = { state = {}, LAND_MS = 200, ROLL_DROP = 0.5, FALL_VMAX = 1.9 }

local function trFallRollStart(zombie, k, now, drop)
    if trShove.state[k] then return false end
    local fwd = zombie:getForwardDirection()
    local fx, fy = fwd:getX(), fwd:getY()
    trShove.state[k] = { zombie = zombie, t = now, phase = 3, r0 = now, behind = true, land = true, fx = fx, fy = fy }
    zombie:setVariable("TRShoveRoll", true)
    print("[Tracer] land roll start zid=" .. tostring(zombie:getOnlineID())
        .. " drop=" .. string.format("%.2f", drop)
        .. " at " .. string.format("%.2f,%.2f", zombie:getX(), zombie:getY())
        .. " dir=" .. string.format("%.2f,%.2f", fx, fy))
    return true
end

local function trFallRestore(zombie, st)
    if st.hit then
        -- 낙하 중 무기에 맞았다: 그 피해는 남긴다
        st.hp = zombie:getHealth()
        st.hit = false
    elseif zombie:getHealth() < st.hp then
        local lost = st.hp - zombie:getHealth()
        st.dmg = (st.dmg or 0) + lost
        print("[Tracer] fall damage zid=" .. tostring(zombie:getOnlineID()) .. " dmg=" .. string.format("%.2f", lost)
            .. " hp " .. string.format("%.2f->%.2f", st.hp, zombie:getHealth()) .. " (undone, back to " .. string.format("%.2f", st.hp) .. ")")
        _a.restoreHealth(zombie, st.hp)
    end
    if zombie:isFakeDead() then
        zombie:setFakeDead(false)
        st.fake = true
        -- setFakeDead(true) 가 절반 확률로 crawlerType 2 를 건다. 기는 좀비가 아니면 되돌린다
        if zombie:getCrawlerType() == 2 and not zombie:isCrawling() then zombie:setCrawlerType(0) end
    end
    if zombie:isFallOnFront() then
        zombie:setFallOnFront(false)
        st.front = true
    end
    if zombie:isBecomeCrawler() then zombie:setBecomeCrawler(false) end
    if not zombie:isCanWalk() and not zombie:isCrawling() then
        zombie:setCanWalk(true)
        zombie:setCrawlerType(0)
        st.walk = true
    end
end

local function trFallUpdate(zombie)
    local k = zkey(zombie)
    local st = trFall.state[k]
    if st and st.zombie ~= zombie then
        trFall.state[k] = nil
        st = nil
    end
    local name = tostring(zombie:getCurrentActionContextStateName())
    -- 낙하 속도 상한: 착지 등급을 "피해 없음"으로 묶는다(위 주석)
    if zombie:getLastFallSpeed() > trFall.FALL_VMAX then
        zombie:setLastFallSpeed(trFall.FALL_VMAX)
        if st then st.vcap = true end
    end
    local inFall = zombie:isbFalling() or name == "falling"
    local fakeFall = name == "falldown-fakedead" or name == "falldown-fakedead-ragdoll"
    local fakeLie = name == "fakedead"
    if inFall or fakeFall or fakeLie then
        if not st then
            st = { zombie = zombie, hp = zombie:getHealth(), t0 = getTimestampMs(), z0 = zombie:getZ() }
            trFall.state[k] = st
            print("[Tracer] fall start zid=" .. tostring(zombie:getOnlineID()) .. " at=("
                .. string.format("%.2f,%.2f,%.2f", zombie:getX(), zombie:getY(), zombie:getZ()) .. ") hp=" .. tostring(st.hp)
                .. " state=" .. name)
        end
        if fakeFall then
            if not st.fakeFall then
                st.fakeFall = true
                st.recover = true
                print("[Tracer] fakedead fall intercepted zid=" .. tostring(zombie:getOnlineID())
                    .. " state=" .. name .. " ms=" .. tostring(getTimestampMs() - st.t0))
            end
            -- 쓰러지는 클립을 끝까지 기다리지 않고 fakedead 로 넘긴다(전이 조건이 이 이벤트 하나)
            zombie:reportEvent("ActiveAnimFinishing")
        elseif name == "falling" and not zombie:isbFalling() and not zombie:isDead() then
            -- 땅에 닿았는데 아직 falling 상태 = 착지 클립 재생 중
            local now = getTimestampMs()
            if not st.landAt then
                st.landAt = now
                local drop = st.z0 - zombie:getZ()
                if drop >= trFall.ROLL_DROP then
                    st.roll = trFallRollStart(zombie, k, now, drop)
                end
            end
            if st.roll or now - st.landAt >= trFall.LAND_MS then
                zombie:setVariable("bLandAnimFinished", true)
                if not st.landCut then
                    st.landCut = true
                    print("[Tracer] fall landing cut zid=" .. tostring(zombie:getOnlineID())
                        .. " ms=" .. tostring(now - st.t0) .. " landed_ms=" .. tostring(now - st.landAt))
                end
            end
        elseif fakeLie then
            st.recover = true
            -- FakeDeadZombieState.enter 가 끈 것을 되돌린다(exit 는 fakeDead 만 지운다)
            zombie:setVisibleToNPCs(true)
            if not st.fakeLie then
                st.fakeLie = true
                print("[Tracer] fakedead cleared, to onground zid=" .. tostring(zombie:getOnlineID())
                    .. " ms=" .. tostring(getTimestampMs() - st.t0))
            end
        end
        trFallRestore(zombie, st)
    elseif st and st.recover and (name == "onground" or name == "getup"
        or name == "getup-fromOnBack" or name == "getup-fromOnFront") then
        -- 죽은 척에서 빠져나와 일어나는 중: 플래그가 다시 서지 않게 지키고 바로 일어나게 한다
        trFallRestore(zombie, st)
        if name == "onground" then
            if zombie:getReanimateTimer() > 0 then zombie:setReanimateTimer(0) end
            if not st.lie then
                st.lie = true
                print("[Tracer] fakedead quick getup zid=" .. tostring(zombie:getOnlineID())
                    .. " ms=" .. tostring(getTimestampMs() - st.t0))
            end
        end
    elseif st then
        trFallRestore(zombie, st)
        trFall.state[k] = nil
        -- 착지 클립이 없으면 falling 상태가 착지한 틱에 바로 끝나 위 착지 분기를 못 거친다: 여기서 구르기를 건다
        if not st.roll and not st.recover and not st.landAt and not zombie:isOnFloor() and not zombie:isDead() then
            local drop = st.z0 - zombie:getZ()
            if drop >= trFall.ROLL_DROP then
                st.roll = trFallRollStart(zombie, k, getTimestampMs(), drop)
            end
        end
        print("[Tracer] fall end zid=" .. tostring(zombie:getOnlineID()) .. " ms=" .. tostring(getTimestampMs() - st.t0)
            .. " drop=" .. string.format("%.2f", st.z0 - zombie:getZ()) .. " hp=" .. tostring(zombie:getHealth())
            .. " undone: damage=" .. string.format("%.2f", st.dmg or 0) .. " fakeDead=" .. tostring(st.fake == true)
            .. " fallOnFront=" .. tostring(st.front == true) .. " canWalk=" .. tostring(st.walk == true)
            .. " fakeState=" .. tostring(st.recover == true) .. " landCut=" .. tostring(st.landCut == true)
            .. " roll=" .. tostring(st.roll == true) .. " vcap=" .. tostring(st.vcap == true)
            .. " state=" .. name)
    end
end

Events.OnHitZombie.Add(function(zombie, attacker)
    local st = trFall.state[zkey(zombie)]
    if st and st.zombie == zombie then st.hit = true end
end)

-- 안전망: 좀비가 사라지면 표를 비운다
Events.OnTick.Add(function()
    for k, st in pairs(trFall.state) do
        if not st.zombie or st.zombie:isDead() or getTimestampMs() - st.t0 > 15000 then
            trFall.state[k] = nil
        end
    end
end)

-- ── 트레이서: 상태 기록 (12-06) ──────────────────────────────────────────────
-- 검증용 로그. 체력·크롤러·죽은 척·걷기 가능·바닥 누움이 바뀔 때마다, 그리고 죽거나 추적이 끊길 때 한 줄씩 남긴다.
-- 체력 변화의 원인은 cause 로 구분한다: fall(낙하 중) / hit(직전 0.5초 안에 OnHitZombie) / other.
-- 낙하 피해는 trFall 이 되돌리기 전에 "[Tracer] fall damage" 로 따로 찍힌다.
local trWatch = { state = {}, LOST_MS = 3000 }

local function trWatchDesc(zombie)
    return "hp=" .. string.format("%.2f", zombie:getHealth())
        .. " crawler=" .. tostring(zombie:isCrawling()) .. " becomeCrawler=" .. tostring(zombie:isBecomeCrawler())
        .. " fakeDead=" .. tostring(zombie:isFakeDead()) .. " canWalk=" .. tostring(zombie:isCanWalk())
        .. " onFloor=" .. tostring(zombie:isOnFloor()) .. " falling=" .. tostring(zombie:isbFalling())
        .. " state=" .. tostring(zombie:getCurrentActionContextStateName())
        .. " at=(" .. string.format("%.2f,%.2f,%.2f", zombie:getX(), zombie:getY(), zombie:getZ()) .. ")"
end

local function trWatchUpdate(zombie)
    local k = zkey(zombie)
    local now = getTimestampMs()
    local w = trWatch.state[k]
    if w and w.zombie ~= zombie then w = nil end
    local hp, crawl, fake, walk, floor = zombie:getHealth(), zombie:isCrawling(), zombie:isFakeDead(),
        zombie:isCanWalk(), zombie:isOnFloor()
    if not w then
        trWatch.state[k] = { zombie = zombie, hp = hp, crawl = crawl, fake = fake, walk = walk, floor = floor,
            seen = now, zid = zombie:getOnlineID() }
        print("[Tracer] status tracking zid=" .. tostring(zombie:getOnlineID()) .. " " .. trWatchDesc(zombie))
        return
    end
    w.seen = now
    local changed = nil
    if math.abs(hp - w.hp) > 0.0001 then
        local cause = "other"
        if zombie:isbFalling() or trFall.state[k] then cause = "fall"
        elseif w.hitAt and now - w.hitAt < 500 then cause = "hit" end
        changed = "hp " .. string.format("%.2f->%.2f", w.hp, hp) .. " cause=" .. cause
    end
    if crawl ~= w.crawl then changed = (changed and (changed .. ", ") or "") .. "crawler " .. tostring(w.crawl) .. "->" .. tostring(crawl) end
    if fake ~= w.fake then changed = (changed and (changed .. ", ") or "") .. "fakeDead " .. tostring(w.fake) .. "->" .. tostring(fake) end
    if walk ~= w.walk then changed = (changed and (changed .. ", ") or "") .. "canWalk " .. tostring(w.walk) .. "->" .. tostring(walk) end
    if floor ~= w.floor then changed = (changed and (changed .. ", ") or "") .. "onFloor " .. tostring(w.floor) .. "->" .. tostring(floor) end
    if changed then
        print("[Tracer] status change zid=" .. tostring(zombie:getOnlineID()) .. " [" .. changed .. "] " .. trWatchDesc(zombie))
        w.hp, w.crawl, w.fake, w.walk, w.floor = hp, crawl, fake, walk, floor
    end
end

Events.OnHitZombie.Add(function(zombie, attacker)
    local w = trWatch.state[zkey(zombie)]
    if w and w.zombie == zombie then w.hitAt = getTimestampMs() end
end)

Events.OnZombieDead.Add(function(zombie)
    if not isTracer(zombie) then return end
    local k = zkey(zombie)
    local w = trWatch.state[k]
    local cause = "other"
    if zombie:isbFalling() or trFall.state[k] then cause = "fall"
    elseif zombie:isFakeDead() then cause = "fakeDead corpse"
    elseif w and w.hitAt and getTimestampMs() - w.hitAt < 500 then cause = "hit" end
    print("[Tracer] DEAD zid=" .. tostring(zombie:getOnlineID()) .. " cause=" .. cause .. " " .. trWatchDesc(zombie))
    trWatch.state[k] = nil
end)

-- 죽음 이벤트 없이 갱신이 끊긴 경우(시체로 바뀜·디스폰·청크 언로드)
Events.OnTick.Add(function()
    local now = getTimestampMs()
    for k, w in pairs(trWatch.state) do
        if now - w.seen > trWatch.LOST_MS then
            trWatch.state[k] = nil
            print("[Tracer] status lost (no update for " .. tostring(now - w.seen) .. " ms, no death event) zid=" .. tostring(w.zid)
                .. " last: hp=" .. string.format("%.2f", w.hp) .. " crawler=" .. tostring(w.crawl)
                .. " fakeDead=" .. tostring(w.fake) .. " canWalk=" .. tostring(w.walk) .. " onFloor=" .. tostring(w.floor))
        end
    end
end)

-- ── 트레이서: 문 밀고 들어가기 / 낮은 물체 넘기 (12-06) ─────────────────────
-- 사용자 요청: 트레이서는 눈앞의 장애물을 무작정 두드리지 말고, 넘을 수 있으면 넘는다.
--   - 잠기지 않은 닫힌 문: 어깨로 밀어 열고 그대로 달려 들어간다
--   - 허리 높이 물체(카운터·낮은 선반·상자 등, 통행만 막고 시야는 안 막는 칸): 위로 미끄러져 넘는다 (HoodSlide)
-- 잠긴 문·바리케이드·차고 문·막힌 문은 건드리지 않는다(바닐라 thump 그대로).
-- 구현은 뛰어내리기(trLeap)와 같은 방식: hitreaction/TRPass_<종류>.xml 을 TRPassT(0~1)로 재생하고
-- 같은 진행도로 좌표를 경로 표 위에 놓는다. 지나가는 동안은 충돌을 끈다(문틀·물체 통과).
-- 그래서 뒤쪽이 비어 있는지 미리 본다.
-- 경로 표 a = 문 선(또는 물체 앞면)에서의 거리(타일, + = 출발 쪽), 30fps.
-- 문은 ToggleDoor 로 연다. 좀비를 넘기면 IsoDoor.ToggleDoorActual 이 player 가 null 이라 예외를 내므로
-- (player.isLocalPlayer()) 로컬 플레이어를 넘긴다. 잠금 여부는 그 전에 직접 걸러서 열쇠 판정을 타지 않는다.
local trPassPaths = {
    DoorBarge = { dur = 1.2667, a = {
        1.0392, 0.9571, 0.8437, 0.7072, 0.5644, 0.4297, 0.3105, 0.2073, 0.1159, 0.0297,
        -0.0576, -0.1501, -0.2494, -0.3557, -0.4701, -0.5948, -0.7300, -0.8733, -1.0217, -1.1730,
        -1.3259, -1.4796, -1.6335, -1.7874, -1.9414, -2.0954, -2.2493, -2.4033, -2.5573, -2.7113,
        -2.8653, -3.0192, -3.1732, -3.3272, -3.4804, -3.6297, -3.7663, -3.8777, -3.9580 } },
    -- 12-10: 높은 담장 넘기(후보 B: WallRun -> ReverseVault -> FreeJump 를 이은 TR_WallVault.X, 30fps).
    -- a = 담장 선까지 남은 거리(타일, + = 출발 쪽). 클립은 제자리이고 몸이 오르내리는 높이만 클립 안에 있다.
    -- speed: 이 종류만의 재생 배속(사용자 지정 1.3).
    WallVault = { dur = 1.7833, speed = 1.3, a = {
        2.1183, 1.9699, 1.8240, 1.6835, 1.5523, 1.4354, 1.3095, 1.1906, 1.0706, 0.9528,
        0.8353, 0.7205, 0.6222, 0.5415, 0.4795, 0.4309, 0.3852, 0.3396, 0.2962, 0.2584,
        0.2286, 0.1907, 0.1516, 0.1097, 0.0689, 0.0390, 0.0262, 0.0179, 0.0101, 0.0042,
        0.0004, -0.0032, -0.0352, -0.0962, -0.1592, -0.2247, -0.2937, -0.3662, -0.4405, -0.5148,
        -0.5902, -0.6673, -0.7464, -0.8275, -0.9103, -0.9916, -1.0725, -1.1569, -1.2419, -1.3245,
        -1.4031, -1.4778, -1.5498, -1.6205 } },
    -- 12-12 (3D 뷰어 확정, TR_WallClimb1.X / TR_WallClimb1Top.X): 1층 벽 클라임: 왼발 벽 디딤 -> 오른발로 옥상 모서리 밟고 박차기 -> 공중 앞구르기 착지(벽선 너머 1.12타일).
    -- a = 벽선까지 남은 거리(타일, + = 출발 쪽). up = 올라가는 층수, upPct = 골반이 벽선을 넘는 진행도(여기서 텔레포트하고 Top 클립으로 하드컷).
    -- shiftEnd = 첫 벽 디딤 진행도(도움닫기 보정이 여기서 끝난다), p0max = 벽 디딤 2프레임 전(이보다 늦게 시작하지 않는다),
    -- minDist = 이보다 벽에 가까우면 발이 벽을 파고들어 이 흐름을 쓰지 않는다(1층은 예전 흐름으로).
    WallClimb1 = { dur = 1.8667, speed = 1.4, up = 1, upPct = 0.5179, shiftEnd = 0.2143, p0max = 0.1786, minDist = 0.670, a = {
        1.3700, 1.3433, 1.3000, 1.2400, 1.1800, 1.1233, 1.0700, 1.0167, 0.9667, 0.9200,
        0.8667, 0.8167, 0.7700, 0.7300, 0.6867, 0.6400, 0.6000, 0.5600, 0.5200, 0.4933,
        0.4933, 0.4933, 0.4733, 0.4067, 0.3400, 0.2600, 0.1767, 0.0900, -0.0100, -0.1100,
        -0.2100, -0.3167, -0.4167, -0.5100, -0.5767, -0.6267, -0.6600, -0.6600, -0.6600, -0.6600,
        -0.6600, -0.6600, -0.6600, -0.7133, -0.7633, -0.8100, -0.8567, -0.9000, -0.9400, -0.9600,
        -0.9833, -1.0100, -1.0500, -1.0800, -1.1000, -1.1133, -1.1200 } },
    -- 12-12 (3D 뷰어 확정, TR_WallClimb2.X / TR_WallClimb2Top.X): 2층 벽 오르기: 벽 세 번 디딤 -> 옥상 모서리 넘어 Webster 착지(벽선 너머 0.99타일).
    -- a = 벽선까지 남은 거리(타일, + = 출발 쪽). up = 올라가는 층수, upPct = 골반이 벽선을 넘는 진행도(여기서 텔레포트하고 Top 클립으로 하드컷).
    -- shiftEnd = 첫 벽 디딤 진행도(도움닫기 보정이 여기서 끝난다), p0max = 벽 디딤 2프레임 전(이보다 늦게 시작하지 않는다),
    -- minDist = 이보다 벽에 가까우면 발이 벽을 파고들어 이 흐름을 쓰지 않는다(1층은 예전 흐름으로).
    WallClimb2 = { dur = 2.3333, speed = 1.1, up = 2, upPct = 0.6000, shiftEnd = 0.1429, p0max = 0.1143, minDist = 0.489, a = {
        1.3060, 1.2793, 1.2260, 1.1460, 1.0660, 0.9827, 0.8960, 0.8160, 0.7360, 0.6560,
        0.5893, 0.5460, 0.5260, 0.5260, 0.5260, 0.5260, 0.5260, 0.5260, 0.5260, 0.5260,
        0.5260, 0.5260, 0.5093, 0.4627, 0.4160, 0.3893, 0.3727, 0.3660, 0.3593, 0.3560,
        0.3560, 0.3493, 0.3427, 0.3360, 0.3360, 0.3360, 0.3260, 0.3060, 0.2727, 0.2260,
        0.1527, 0.0660, -0.0340, -0.1473, -0.2607, -0.3740, -0.4740, -0.5607, -0.6340, -0.6807,
        -0.7073, -0.7140, -0.7140, -0.7140, -0.7140, -0.7140, -0.7140, -0.7140, -0.7140, -0.7340,
        -0.7540, -0.7740, -0.7940, -0.8140, -0.8407, -0.8640, -0.8840, -0.9107, -0.9407, -0.9740,
        -0.9940 } },
    HoodSlide = { dur = 1.6667, a = {
        0.4896, 0.4098, 0.3052, 0.1878, 0.0736, -0.0281, -0.1157, -0.1903, -0.2550, -0.3137,
        -0.3705, -0.4287, -0.4892, -0.5519, -0.6160, -0.6809, -0.7462, -0.8116, -0.8771, -0.9425,
        -1.0078, -1.0726, -1.1366, -1.1992, -1.2597, -1.3178, -1.3731, -1.4257, -1.4760, -1.5244,
        -1.5711, -1.6164, -1.6602, -1.7018, -1.7405, -1.7764, -1.8113, -1.8490, -1.8948, -1.9542,
        -2.0324, -2.1333, -2.2578, -2.4034, -2.5647, -2.7350, -2.9062, -3.0701, -3.2161, -3.3328,
        -3.4160 } },
}
-- SPEED: 재생 배속. 경로 표에 speed 가 있으면 그 종류는 그 값을 쓴다. ALIGN: 타일 방향과의 정렬 하한. DOOR_REACH/SLIDE_REACH: 발동 거리 상한(타일).
-- CLIP_W: HoodSlide 클립이 넘는 폭(타일), 실제 물체 깊이에 맞춰 늘이거나 줄인다. DOOR_HIT: 어깨가 문에 닿는 진행도.
-- DOOR_CUT: 문을 지나 이만큼 가면 끊고 스프린트로 넘긴다(타일). SCAN_MS: 판정 주기. OPEN_MS: 문 직접 열기 재시도 간격.
-- SLIDE_SURF_MAX: 넘을 수 있는 물체 윗면 높이 상한(타일 속성 Surface, 픽셀). 인게임 로그(surface=)를 보고 조정할 값.
local trPass = { SPEED = 1.7, ALIGN = 0.85, DOOR_REACH = 1.14, SLIDE_REACH = 0.60, CLIP_W = 1.4362,
    DOOR_HIT = 0.22, DOOR_CUT = 2.5, SLIDE_SURF_MAX = 50, SCAN_MS = 60, OPEN_MS = 800,
    state = {}, scan = {}, opened = {}, skipLog = {} }

local function trPassFlag(sq, name)
    local f = IsoFlagType[name]
    if f == nil then return false end
    return sq:has(f)
end

-- a -> b (방향 dx,dy) 사이 변이 벽·창문·문·담장으로 막혔는지
local function trPassEdgeClosed(a, b, dx, dy)
    if not a or not b then return true end
    if a:isWallTo(b) or a:isWindowTo(b) or a:isDoorTo(b) then return true end
    local owner, sfx
    if dy < 0 then owner, sfx = a, "N" elseif dy > 0 then owner, sfx = b, "N"
    elseif dx < 0 then owner, sfx = a, "W" else owner, sfx = b, "W" end
    return trPassFlag(owner, "Hoppable" .. sfx) or trPassFlag(owner, "collide" .. sfx)
        or trPassFlag(owner, "Wall" .. sfx) or trPassFlag(owner, "WallNW")
end

local function trPassFreeSquare(S)
    return S ~= nil and S:TreatAsSolidFloor() and not S:isSolid() and not S:isSolidTrans() and not S:HasStairs()
end

-- 넘을 수 있는 낮은 물체 칸인가. 통행만 막는 칸(solidtrans)이면서, 그 칸 물체의 윗면 높이(타일 속성
-- Surface, 픽셀)가 SLIDE_SURF_MAX 이하여야 한다. 윗면 값이 없는 물체(냉장고·옷장·키 큰 선반 등)는
-- 키 큰 물체로 보고 넘지 않는다. 두 번째 반환값 = 읽은 윗면 높이(로그용).
-- 12-06: 높이 값은 "물건을 올려놓는 면"의 높이라, 그 위로 솟은 부분이 있는 가구(거울 달린 서랍장,
-- 2층 침대, 화덕, 드릴 프레스, 등받이 높은 부스 좌석 등)는 값만 낮게 잡혀 뚫고 지나간다.
-- 바닐라 42.22.2 에서 넘을 수 있던 405묶음을 스프라이트로 하나씩 보고 고른 제외 목록(39묶음).
-- 열쇠: 이름 있는 가구는 "CustomName / GroupName", 이름 없는 타일은 스프라이트 이름.
local trPassNoSlide = {
    ["Bed / Gallery"] = true, ["Cabinet / Grey File"] = true, ["Cabinet / White File"] = true,
    ["Counter / Employee Bank"] = true, ["Counter / Oak Employee Bank"] = true, ["Deluxe / Espresso"] = true,
    ["Double Stacked Hay / "] = true, ["Jukebox / Oldies"] = true, ["Machine / PAWS Pinball"] = true,
    ["Piano / Western"] = true, ["Popcorn Machine / "] = true, ["Soda Machine / SlurpBurp"] = true,
    ["crafted_02_24"] = true, ["crafted_02_25"] = true, ["crafted_02_26"] = true, ["crafted_02_27"] = true,
    ["crafted_02_28"] = true, ["crafted_02_29"] = true, ["crafted_02_30"] = true, ["crafted_02_31"] = true,
    ["crafted_02_64"] = true, ["crafted_02_66"] = true, ["crafted_02_67"] = true, ["crafted_02_72"] = true,
    ["crafted_02_74"] = true, ["crafted_02_75"] = true, ["industry_02_264"] = true, ["industry_02_265"] = true,
    ["industry_02_266"] = true, ["industry_02_267"] = true, ["industry_02_268"] = true, ["industry_02_269"] = true,
    ["industry_02_270"] = true, ["industry_02_271"] = true, ["industry_02_46"] = true, ["industry_02_47"] = true,
    ["industry_02_49"] = true, ["industry_02_50"] = true, ["location_business_bank_01_71"] = true,
}

local function trPassNoSlideKey(obj, props)
    local cn = props:get("CustomName") or ""
    local gn = props:get("GroupName") or ""
    if cn ~= "" or gn ~= "" then return cn .. " / " .. gn end
    local sprite = obj:getSprite()
    return sprite and sprite:getName() or nil
end

local function trPassLowObject(S)
    if not S or S:isSolid() or not S:isSolidTrans() then return false, -1 end
    local top = 0
    local list = S:getObjects()
    for i = 0, list:size() - 1 do
        local obj = list:get(i)
        local props = obj:getProperties()
        if props then
            local key = trPassNoSlideKey(obj, props)
            if key and trPassNoSlide[key] then return false, props:getSurface(), "excluded furniture: " .. key end
            local h = props:getSurface()
            -- 12-06: 윗면 값이 없는 낮은 가구(피크닉 테이블·고정 좌석·낮은 진열대 등)는 ItemHeight 로 본다.
            -- 영상 22번에서 피크닉 테이블(Surface 없음, ItemHeight=34)을 못 넘고 제자리 달리기를 했다.
            if h <= 0 and props:has("ItemHeight") then h = props:getItemHeight() end
            if h > top then top = h end
        end
    end
    return top > 0 and top <= trPass.SLIDE_SURF_MAX, top
end

-- 건너뛴 이유 로그(좀비·이유별 2초에 한 번)
local function trPassSkip(zombie, k, reason)
    local now = getTimestampMs()
    local key = tostring(k) .. reason
    local last = trPass.skipLog[key]
    if last and now - last < 2000 then return end
    trPass.skipLog[key] = now
    print("[Tracer] pass skipped zid=" .. tostring(zombie:getOnlineID()) .. " reason=" .. reason)
end

local function trPassIsDoor(o)
    return instanceof(o, "IsoDoor") or (instanceof(o, "IsoThumpable") and o:isDoor())
end

-- sq 와 그 앞 칸 T 사이 변에 있는 문 (없으면 nil)
local function trPassDoorOnEdge(sq, T, dx, dy)
    local owner, north
    if dy < 0 then owner, north = sq, true elseif dy > 0 then owner, north = T, true
    elseif dx < 0 then owner, north = sq, false else owner, north = T, false end
    if not owner then return nil end
    local list = owner:getSpecialObjects()
    for i = 0, list:size() - 1 do
        local o = list:get(i)
        if trPassIsDoor(o) and o:isNorth() == north then return o end
    end
    return nil
end

-- 트레이서가 열 수 있는 문인가: 닫혀 있고, 잠기지 않았고, 바리케이드·차고 문·막힌 문이 아님
local function trPassDoorOpenable(door)
    if door:IsOpen() or door:isBarricaded() then return false end
    if door:isLocked() or door:isLockedByKey() then return false end
    if door:isObstructed() then return false end
    if instanceof(door, "IsoDoor") and IsoDoor.getGarageDoorIndex(door) ~= -1 then return false end
    if IsoDoor.getDoubleDoorIndex(door) ~= -1 and IsoDoor.isDoubleDoorObstructed(door) then return false end
    return true
end

local function trPassOpenDoor(zombie, door)
    local pl = getPlayer()
    if not pl then return false end
    local ok, err = pcall(function() door:ToggleDoor(pl) end)
    if not ok then
        print("[Tracer] door toggle error zid=" .. tostring(zombie:getOnlineID()) .. " err=" .. tostring(err))
    end
    return door:IsOpen()
end

-- 경로 값 a 를 진행 방향 거리 s(문 선·물체 앞면 기준, + = 넘어간 쪽)로
local function trPassAcross(st, a)
    if st.kind ~= "HoodSlide" then return -a end
    if a >= 0 then return -a end
    local W, w = trPass.CLIP_W, st.width
    if a >= -W then return (-a) * w / W end
    return w + (-a - W)
end

local function trPassAt(st, pct)
    local A = st.P.a
    local n = #A
    local f = 1 + pct * (n - 1)
    local i = math.floor(f)
    local a
    if i >= n then a = A[n] else a = A[i] + (A[i + 1] - A[i]) * (f - i) end
    if st.shift ~= 0 and pct < st.takeoff then a = a + st.shift * (1 - (pct - st.p0) / (st.takeoff - st.p0)) end
    return trPassAcross(st, a)
end

local function trPassPlace(zombie, st, pct)
    local s = trPassAt(st, pct)
    local x, y = st.nearX + st.dx * s, st.nearY + st.dy * s
    zombie:setCollidable(false)
    zombie:setX(x)
    zombie:setY(y)
    zombie:setLastX(x)
    zombie:setLastY(y)
    zombie:setForwardDirection(st.dx, st.dy)
    return s
end

local function trPassEnd(zombie, st, why)
    local k = zkey(zombie)
    trPass.state[k] = nil
    zombie:setVariable("TRPassActive", false)
    zombie:setVariable("TRPassKind", "")
    zombie:setVariable("TRPassTop", false)
    if zombie:isVariable("hitreaction", "TRPass") then
        zombie:setVariable("hitreaction", "")
    end
    if why == "done" then
        zombie:reportEvent("ActiveAnimFinishing")
        trLeap.after[k] = getTimestampMs()     -- 끝난 뒤 멈춰 서면 추격을 다시 거는 처리는 trLeapUpdate 와 공용
        trFence.goal[k] = st.goal              -- 표적 없이 소리 쪽으로 가다 담장을 넘었다: 그 자리로 다시 간다
    end
    print("[Tracer] pass end (" .. why .. ") kind=" .. tostring(st.kind) .. " zid=" .. tostring(zombie:getOnlineID())
        .. " at=(" .. string.format("%.2f,%.2f", zombie:getX(), zombie:getY())
        .. ") ms=" .. tostring(getTimestampMs() - st.t0))
end

-- 벽 오르기(12-12) 층 이동. trWallUpTeleport 와 같은 순서: setZ 만 하면 snapZToCurrentSquare 가
-- 아래층 current 기준으로 z 를 깎으므로 current 를 먼저 위층 칸으로 잡고 setMovingSquareNow.
local function trPassClimbUp(zombie, st)
    local x, y = zombie:getX(), zombie:getY()
    local tz = st.z0 + st.P.up
    local destSq = getCell():getGridSquare(math.floor(x), math.floor(y), tz)
    print("[Tracer] wallclimb teleport kind=" .. tostring(st.kind) .. " zid=" .. tostring(zombie:getOnlineID())
        .. " at=(" .. string.format("%.2f,%.2f", x, y) .. ") z " .. tostring(st.z0) .. " -> " .. tostring(tz)
        .. " sq=" .. tostring(destSq ~= nil))
    if not destSq then return false end
    st.top = true
    zombie:setZ(tz)
    zombie:setLastZ(tz)
    zombie:setCurrent(destSq)
    zombie:setMovingSquareNow()
    zombie:setVariable("TRPassTop", true)
    return true
end

-- 진행 중이면 true
local function trPassUpdate(zombie)
    local k = zkey(zombie)
    local st = trPass.state[k]
    if st and st.zombie ~= zombie then
        trPass.state[k] = nil
        st = nil
    end
    if not st then
        if zombie:getVariableBoolean("TRPassActive") then zombie:setVariable("TRPassActive", false) end
        return false
    end
    local pct = st.p0 + (getTimestampMs() - st.t0) / 1000 * (st.P.speed or trPass.SPEED) / st.P.dur
    if st.door and not st.hit and pct >= trPass.DOOR_HIT then
        st.hit = true
        if not st.door:IsOpen() and not trPassOpenDoor(zombie, st.door) then
            -- 그 사이 잠겼거나 막혔다: 문 앞에서 멈춘다(충돌을 끈 채로 닫힌 문을 지나가지 않게)
            trPassEnd(zombie, st, "door stuck")
            return false
        end
        print("[Tracer] pass door opened zid=" .. tostring(zombie:getOnlineID()))
    end
    if st.P.up and not st.top and pct >= st.P.upPct then
        -- 벽 오르기(12-12): 골반이 벽선을 넘는 순간 위층으로 올리고 Top 클립(같은 자세, 위층 기준 높이)으로 하드컷
        trPassPlace(zombie, st, pct)
        if not trPassClimbUp(zombie, st) then
            trPassEnd(zombie, st, "no dest square")
            return false
        end
    end
    if pct >= st.cutPct then
        trPassPlace(zombie, st, st.cutPct)
        trPassEnd(zombie, st, "done")
        return true
    end
    zombie:setVariable("TRPassT", pct)
    if not zombie:isVariable("hitreaction", "TRPass") then
        zombie:setVariable("hitreaction", "TRPass")
    end
    trPassPlace(zombie, st, pct)
    return true
end

local function trPassStart(zombie, kind, o)
    local P = trPassPaths[kind]
    local st = { zombie = zombie, kind = kind, P = P, t0 = getTimestampMs(), p0 = 0, shift = 0, takeoff = 0,
        nearX = o.nearX, nearY = o.nearY, dx = o.dx, dy = o.dy, width = o.width or 0, door = o.door, hit = false,
        goal = o.goal }
    local A = P.a
    local n = #A
    -- 도움닫기 끝(a 가 0 을 지나는 지점)
    for i = 1, n do
        if A[i] <= 0 then st.takeoff = (i - 1) / (n - 1) break end
    end
    if o.dist > A[1] then
        -- 클립 시작점보다 멀다: 차이를 도움닫기 동안 서서히 없앤다
        st.shift = o.dist - A[1]
    else
        -- 클립 시작점보다 가깝다: 그 거리에 해당하는 프레임부터 튼다
        for i = 1, n - 1 do
            if A[i + 1] <= o.dist then
                st.p0 = ((i - 1) + (A[i] - o.dist) / (A[i] - A[i + 1])) / (n - 1)
                break
            end
        end
    end
    -- 벽 오르기(12-12): 너무 가까워 벽 디딤 뒤에서 시작하게 되면 디딤 2프레임 전(p0max)에서 틀고
    -- 모자란 거리(음수)를 디딤 순간(shiftEnd)까지 줄인다. 도움닫기 보정 끝도 디딤 순간으로.
    if P.shiftEnd then st.takeoff = P.shiftEnd end
    if P.p0max and st.p0 > P.p0max then
        local f = 1 + P.p0max * (n - 1)
        local i = math.floor(f)
        local aAt = A[i] + (A[i + 1] - A[i]) * (f - i)
        st.p0 = P.p0max
        st.shift = o.dist - aAt
    end
    if P.up then
        st.z0 = math.floor(zombie:getZ())
        st.top = false
    end
    zombie:setVariable("TRPassTop", false)
    -- 끊는 지점: 문은 DOOR_CUT 타일 지난 곳, 뒤가 막혀 있으면 그 앞(o.maxS)
    local limit = o.maxS
    if kind == "DoorBarge" and (not limit or limit > trPass.DOOR_CUT) then limit = trPass.DOOR_CUT end
    st.cutPct = 1
    if limit then
        local p = st.p0
        while p < 1 do
            if trPassAt(st, p) >= limit then st.cutPct = p break end
            p = p + 0.005
        end
    end
    trPass.state[zkey(zombie)] = st
    zombie:setThumpTarget(nil)
    zombie:setVariable("TRPassKind", kind)
    zombie:setVariable("TRPassT", st.p0)
    zombie:setVariable("TRPassActive", true)
    zombie:setVariable("hitreaction", "TRPass")
    trPassPlace(zombie, st, st.p0)
    print("[Tracer] pass start kind=" .. kind .. " zid=" .. tostring(zombie:getOnlineID())
        .. " dir=(" .. tostring(o.dx) .. "," .. tostring(o.dy) .. ") dist=" .. string.format("%.2f", o.dist)
        .. " p0=" .. string.format("%.2f", st.p0) .. " cut=" .. string.format("%.2f", st.cutPct)
        .. " width=" .. tostring(st.width) .. " maxS=" .. tostring(o.maxS) .. " surface=" .. tostring(o.top)
        .. " target=" .. tostring(zombie:getTarget() ~= nil) .. " goal=" .. (o.goal and (tostring(o.goal.x) .. "," .. tostring(o.goal.y)) or "none"))
end

trPassStartFwd = trPassStart

-- ── 트레이서: 벽 오르기 1층/2층 (12-12, 3D 뷰어 확정 클립) ─────────────────────
-- 표적이 위층에 있고 정면(동서남북, 정렬 ALIGN 이상)으로 벽에 다가오면 벽선까지 PROBE 타일 안에서 시작한다.
-- 표적이 2층 이상 위면 2층(WallClimb2)을 먼저 보고, 안 되면 1층(WallClimb1). 판정 기하는 예전 벽 클라임(원본
-- Climb.isClimbableWallInBounds 이식)과 같다: 착지 칸 바닥·점유·계단, 출발 칸 머리 위, 벽선의 모서리 플래그.
-- 추가로 1층은 착지가 벽선 너머 1.12타일이라 두 번째 칸까지 본다.
-- 벽 앞 칸 바닥(z)에서 앞으로 못 가는 경우(벽·막힘)만 오른다. 창문·문은 다른 동작(창문 다이빙·문 밀기)이 맡는다.
local trClimb = { PROBE = 1.30, ALIGN = 0.85 }

local function trClimbLandingOk(bx, by, z, dx, dy, levels, tiles)
    local cell = getCell()
    for l = 1, levels do
        local up = cell:getGridSquare(bx, by, z + l)
        if up and (up:TreatAsSolidFloor() or up:isSolid() or up:isSolidTrans()) then
            return false, "blocked overhead l=" .. tostring(l)
        end
    end
    local zt = z + levels
    local B = cell:getGridSquare(bx, by, zt)
    local prev = nil
    for k = 1, tiles do
        local S = cell:getGridSquare(bx + dx * k, by + dy * k, zt)
        if not S or not S:TreatAsSolidFloor() then return false, "no floor k=" .. tostring(k) end
        if S:isSolid() or S:isSolidTrans() or S:HasStairs() then return false, "occupied/stairs k=" .. tostring(k) end
        if k == 1 then
            -- 벽선의 모서리 플래그(원본 분기와 같음): 넘는 쪽 칸 또는 출발 쪽 위층 칸의 W/N 변
            local blocked = false
            if dx > 0 then blocked = trWallUpBlockedW(S)
            elseif dx < 0 then blocked = B ~= nil and trWallUpBlockedW(B)
            elseif dy > 0 then blocked = trWallUpBlockedN(S)
            else blocked = B ~= nil and trWallUpBlockedN(B) end
            if blocked then return false, "edge flag blocked" end
        elseif prev and (prev:isWallTo(S) or prev:isWindowTo(S) or prev:isDoorTo(S)) then
            return false, "wall on roof k=" .. tostring(k)
        end
        prev = S
    end
    return true
end

-- 시작했으면 true
local function trClimbTry(zombie, wallTarget)
    if zombie:isbFalling() then return false end
    local sq = zombie:getCurrentSquare()
    if not sq or sq:HasStairs() then return false end
    local z = sq:getZ()
    if zombie:getZ() - z > 0.1 or z >= 30 then return false end
    local fwd = zombie:getForwardDirection()
    local fx, fy = fwd:getX(), fwd:getY()
    local dx, dy = 0, 0
    if math.abs(fx) >= trClimb.ALIGN then
        if fx > 0 then dx = 1 else dx = -1 end
    elseif math.abs(fy) >= trClimb.ALIGN then
        if fy > 0 then dy = 1 else dy = -1 end
    else
        return false
    end
    local x, y = zombie:getX(), zombie:getY()
    local pos, lat
    if dx ~= 0 then pos, lat = x, y else pos, lat = y, x end
    local s = dx + dy
    local line0
    if s > 0 then line0 = math.floor(pos) + 1 else line0 = math.floor(pos) end
    local cell = getCell()
    local sx, sy = sq:getX(), sq:getY()
    local tz = math.floor(wallTarget:getZ())
    for k = 0, 1 do
        local line = line0 + s * k
        local dist = (line - pos) * s
        if dist > trClimb.PROBE then return false end
        local bx, by = sx + dx * k, sy + dy * k
        local B = cell:getGridSquare(bx, by, z)
        if not B then return false end
        if k == 1 then
            -- 한 칸 더 가서 벽이 있는 경우: 그 칸까지는 걸어갈 수 있어야 한다
            if not B:TreatAsSolidFloor() or B:isSolid() or B:isSolidTrans() or B:HasStairs()
                or sq:isBlockedTo(B) or sq:isWallTo(B) or sq:isWindowTo(B) or sq:isDoorTo(B) then return false end
        end
        local Ahead = cell:getGridSquare(bx + dx, by + dy, z)
        local wall = Ahead == nil or Ahead:isSolid() or Ahead:isSolidTrans() or B:isWallTo(Ahead)
        if wall and Ahead and (B:isWindowTo(Ahead) or B:isDoorTo(Ahead)) then wall = false end
        if wall then
            local first, last = 1, 1
            if tz >= z + 2 then first, last = 2, 1 end
            for lv = first, last, -1 do
                local kind = "WallClimb" .. tostring(lv)
                local P = trPassPaths[kind]
                local tiles = 1
                if lv == 1 then tiles = 2 end
                local ok, why = trClimbLandingOk(bx, by, z, dx, dy, lv, tiles)
                if not ok then
                    trLog(zombie, "wallclimb" .. tostring(lv) .. ": " .. tostring(why))
                elseif lv == 1 and dist < P.minDist then
                    -- 벽에 이미 붙었다: 새 클립은 발이 벽을 파고든다 -> 부딪힘 판정의 예전 흐름에 맡긴다
                    trLog(zombie, "wallclimb1: too close dist=" .. string.format("%.2f", dist))
                    return false
                else
                    local base = math.floor(lat)
                    if lat < base + 0.2 then lat = base + 0.2 elseif lat > base + 0.8 then lat = base + 0.8 end
                    local nearX, nearY
                    if dx ~= 0 then nearX, nearY = line, lat else nearX, nearY = lat, line end
                    if dist < 0 then dist = 0 end
                    trPassStart(zombie, kind, { nearX = nearX, nearY = nearY, dx = dx, dy = dy, dist = dist })
                    print("[Tracer] wallclimb start kind=" .. kind .. " zid=" .. tostring(zombie:getOnlineID())
                        .. " from=(" .. string.format("%.2f,%.2f", x, y) .. "," .. tostring(z) .. ") line=" .. tostring(line)
                        .. " dir=(" .. tostring(dx) .. "," .. tostring(dy) .. ") dist=" .. string.format("%.2f", dist)
                        .. " targetZ=" .. tostring(tz))
                    return true
                end
            end
            return false
        end
    end
    return false
end
trClimbTryFwd = trClimbTry

-- 발동 판정. 시작했으면 true
local function trPassTry(zombie)
    local k = zkey(zombie)
    local now = getTimestampMs()
    local last = trPass.scan[k]
    if last and now - last < trPass.SCAN_MS then return false end
    trPass.scan[k] = now

    if isClient() and zombie:isRemoteZombie() then return false end
    -- 12-31: 표적이 없어도 두드리는 중이면 한다 (소리에 끌려가다 문·가구에 막힌 것. 높은 담장과 같은 규칙).
    -- 표적도 없고 두드리지도 않으면 안 한다: 배회하다 마주친 문을 다 열고 다니지 않게
    local target = zombie:getTarget()
    if not target and zombie:getThumpTarget() == nil then return false end
    local sq = zombie:getCurrentSquare()
    if not sq then return false end
    local z = sq:getZ()
    if target and math.floor(target:getZ()) ~= z then return false end
    local goal = nil
    if not target then goal = trFence.soundGoal(zombie) end
    if zombie:isOnFloor() then return false end
    if zombie:getVariableBoolean("TRWallUpActive") or zombie:getVariableBoolean("TRWallUpStarted")
        or zombie:getVariableBoolean("TRClimbWallStarted") then return false end
    local state = zombie:getCurrentState()
    if state == ClimbOverFenceState.instance() or state == ClimbThroughWindowState.instance() then return false end

    local fwd = zombie:getForwardDirection()
    local fx, fy = fwd:getX(), fwd:getY()
    local dx, dy = 0, 0
    if math.abs(fx) >= trPass.ALIGN then
        if fx > 0 then dx = 1 else dx = -1 end
    elseif math.abs(fy) >= trPass.ALIGN then
        if fy > 0 then dy = 1 else dy = -1 end
    else
        return false
    end
    local x, y = sq:getX(), sq:getY()
    local cell = getCell()
    local T = cell:getGridSquare(x + dx, y + dy, z)
    if not T then return false end

    -- 앞 변(문 선 / 물체 앞면)까지의 거리와, 그 선을 넘어 표적까지의 거리
    local line, pos, tpos, base, lat
    if dx ~= 0 then
        if dx > 0 then line = x + 1 else line = x end
        pos, base, lat = zombie:getX(), y, zombie:getY()
        tpos = target and target:getX()
    else
        if dy > 0 then line = y + 1 else line = y end
        pos, base, lat = zombie:getY(), x, zombie:getX()
        tpos = target and target:getY()
    end
    local s = dx + dy
    local dist = (line - pos) * s
    local beyond = 1000                                -- 표적이 없으면 보는 쪽으로 지나간다
    if tpos then beyond = (tpos - line) * s end
    if dist < 0 or beyond <= 0 then return false end

    -- 1) 문
    local door = trPassDoorOnEdge(sq, T, dx, dy)
    if door then
        if dist > trPass.DOOR_REACH or door:IsOpen() then return false end
        if not trPassDoorOpenable(door) then
            trPassSkip(zombie, k, "door not openable (locked/barricaded/garage/obstructed)")
            return false
        end
        local prev, maxS, room = T, nil, true
        for n = 1, 4 do
            local S = cell:getGridSquare(x + dx * n, y + dy * n, z)
            local bad = not trPassFreeSquare(S)
            if not bad and n > 1 and (prev:isWallTo(S) or prev:isDoorTo(S) or prev:isWindowTo(S)) then bad = true end
            if bad then
                if n <= 2 then room = false else maxS = (n - 1) - 0.35 end
                break
            end
            prev = S
        end
        if not room then
            -- 문 뒤에 달려 들어갈 자리가 없다: 모션 없이 문만 연다(두드리지 않게)
            local lastOpen = trPass.opened[k]
            if dist <= 0.6 and (not lastOpen or now - lastOpen > trPass.OPEN_MS) then
                trPass.opened[k] = now
                local ok = trPassOpenDoor(zombie, door)
                print("[Tracer] door opened without barge (no room behind) zid=" .. tostring(zombie:getOnlineID())
                    .. " ok=" .. tostring(ok))
            end
            return false
        end
        local mid = base + 0.5
        if lat < mid - 0.15 then lat = mid - 0.15 elseif lat > mid + 0.15 then lat = mid + 0.15 end
        local nearX, nearY
        if dx ~= 0 then nearX, nearY = line, lat else nearX, nearY = lat, line end
        trPassStart(zombie, "DoorBarge", { nearX = nearX, nearY = nearY, dx = dx, dy = dy, dist = dist, maxS = maxS, door = door, goal = goal })
        return true
    end

    -- 2) 낮은 물체: 통행만 막는 칸(isSolidTrans), 깊이 2칸까지
    if dist > trPass.SLIDE_REACH then return false end
    if T:isSolid() or not T:isSolidTrans() then return false end
    local low, top, excluded = trPassLowObject(T)
    if not low then
        trPassSkip(zombie, k, excluded or ("object too tall or no surface, surface=" .. tostring(top)))
        return false
    end
    if trPassEdgeClosed(sq, T, dx, dy) then return false end
    local depth, prev = 0, sq
    for n = 1, 3 do
        local S = cell:getGridSquare(x + dx * n, y + dy * n, z)
        if not S then return false end
        if n > 1 and trPassEdgeClosed(prev, S, dx, dy) then return false end
        if not S:isSolid() and S:isSolidTrans() then
            if n > 2 or not trPassLowObject(S) then
                trPassSkip(zombie, k, "object too deep or tall behind")
                return false
            end
            depth = n
        else
            break
        end
        prev = S
    end
    if beyond <= depth then return false end          -- 표적이 물체 위/앞에 있다
    local maxS
    for n = depth + 1, depth + 3 do
        local S = cell:getGridSquare(x + dx * n, y + dy * n, z)
        local Pq = cell:getGridSquare(x + dx * (n - 1), y + dy * (n - 1), z)
        local bad = not trPassFreeSquare(S) or S:getVehicleContainer() ~= nil
        if not bad and n > depth + 1 and trPassEdgeClosed(Pq, S, dx, dy) then bad = true end
        if bad then
            if n <= depth + 2 then
                trPassSkip(zombie, k, "no room behind object")
                return false
            end
            maxS = (n - 1) - 0.35
            break
        end
    end
    if lat < base + 0.3 then lat = base + 0.3 elseif lat > base + 0.7 then lat = base + 0.7 end
    local nearX, nearY
    if dx ~= 0 then nearX, nearY = line, lat else nearX, nearY = lat, line end
    trPassStart(zombie, "HoodSlide", { nearX = nearX, nearY = nearY, dx = dx, dy = dy, dist = dist, maxS = maxS, width = depth, top = top, goal = goal })
    return true
end

-- 안전망: OnZombieUpdate 가 끊겨도(좀비 소멸·사망) 상태 표를 비운다
Events.OnTick.Add(function()
    for k, st in pairs(trPass.state) do
        local z = st.zombie
        if not z or z:isDead() or getTimestampMs() - st.t0 > 4000 then
            trPass.state[k] = nil
            if z then
                z:setVariable("TRPassActive", false)
                if z:isVariable("hitreaction", "TRPass") then z:setVariable("hitreaction", "") end
            end
            print("[Tracer] pass released by watchdog kind=" .. tostring(st.kind))
        end
    end
end)

-- ── 트레이서: 가구 옆으로 빠져서 넘거나 돌아가기 (12-06) ────────────────────
-- 엔진 길찾기는 좀비에게 "부수고 지나갈 수 있음"이 고정이라(PathFindRequest: canThump = true)
-- 옮기거나 지은 가구 칸을 지나갈 수 있는 길로 계산한다. 그래서 두드리기를 풀고 경로 탐색에 맡겨도
-- 다시 그 가구로 직진한다. Lua 에서 주변 칸을 직접 훑어
--   1) 가까이에 넘을 수 있는 자리가 있으면 거기로 달려가 HoodSlide 로 넘고
--   2) 없으면 빈 칸으로 표적까지 이어지는 길을 찾아 그 길로 달리고
--   3) 둘 다 없을 때만 두드리게 둔다.
-- 이동은 엔진에 맡길 수 없다(WalkTowardState 가 매 틱 표적 쪽으로 목표를 되돌린다). 그래서 짧은 구간을
-- 매 틱 좌표로 직접 옮긴다(달리기 모션은 그대로 재생된다).
local trSide = { state = {}, SPEED = 4.5, MAX_MS = 2500, RADIUS = 6, SLIDE_STEPS = 3, WALK_PTS = 6 }

-- (x,y) 칸에서 (dx,dy) 방향으로 HoodSlide 가 되는지. trPassTry 의 낮은 물체 판정과 같은 조건.
local function trSideSlideAt(cell, x, y, z, dx, dy, target)
    local sq = cell:getGridSquare(x, y, z)
    local T = cell:getGridSquare(x + dx, y + dy, z)
    if not sq or not T then return nil end
    if T:isSolid() or not T:isSolidTrans() then return nil end
    local low, top = trPassLowObject(T)
    if not low then return nil end
    if trPassEdgeClosed(sq, T, dx, dy) then return nil end
    local depth, prev = 0, sq
    for n = 1, 3 do
        local S = cell:getGridSquare(x + dx * n, y + dy * n, z)
        if not S then return nil end
        if n > 1 and trPassEdgeClosed(prev, S, dx, dy) then return nil end
        if not S:isSolid() and S:isSolidTrans() then
            if n > 2 or not trPassLowObject(S) then return nil end
            depth = n
        else
            break
        end
        prev = S
    end
    local line, tpos
    if dx ~= 0 then
        if dx > 0 then line = x + 1 else line = x end
        tpos = target:getX()
    else
        if dy > 0 then line = y + 1 else line = y end
        tpos = target:getY()
    end
    if (tpos - line) * (dx + dy) <= depth then return nil end
    local maxS
    for n = depth + 1, depth + 3 do
        local S = cell:getGridSquare(x + dx * n, y + dy * n, z)
        local Pq = cell:getGridSquare(x + dx * (n - 1), y + dy * (n - 1), z)
        local bad = not trPassFreeSquare(S) or S:getVehicleContainer() ~= nil
        if not bad and n > depth + 1 and trPassEdgeClosed(Pq, S, dx, dy) then bad = true end
        if bad then
            if n <= depth + 2 then return nil end
            maxS = (n - 1) - 0.35
            break
        end
    end
    return { x = x, y = y, dx = dx, dy = dy, depth = depth, top = top, maxS = maxS, line = line }
end

local trSideDirs = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

-- 좀비 칸에서 빈 칸만 밟아 번져 나가며(반경 RADIUS) 넘을 자리와 표적까지의 길을 찾는다.
-- 반환: { pts = { {x,y}, ... }, slide = 넘을 자리 정보 또는 nil } 또는 nil
local function trSidePlan(zombie, target, slideOnly)
    local sq = zombie:getCurrentSquare()
    if not sq then return nil end
    local cell = getCell()
    local ox, oy, z = sq:getX(), sq:getY(), sq:getZ()
    if math.floor(target:getZ()) ~= z then return nil end
    local gx, gy = math.floor(target:getX()), math.floor(target:getY())
    local R = trSide.RADIUS
    local W = R * 2 + 1
    local function id(x, y) return (x - ox + R) * W + (y - oy + R) end
    local qx, qy, qs, parent = { ox }, { oy }, { 0 }, {}
    local seen = { [id(ox, oy)] = true }
    local head, slide, slideIdx, goalIdx = 1, nil, nil, nil
    while head <= #qx do
        local x, y, steps = qx[head], qy[head], qs[head]
        if not slide and steps <= trSide.SLIDE_STEPS then
            for d = 1, 4 do
                local f = trSideSlideAt(cell, x, y, z, trSideDirs[d][1], trSideDirs[d][2], target)
                if f then slide = f slideIdx = head break end
            end
        end
        if slide then break end
        if x == gx and y == gy then goalIdx = head break end
        local a = cell:getGridSquare(x, y, z)
        for d = 1, 4 do
            local dx, dy = trSideDirs[d][1], trSideDirs[d][2]
            local nx, ny = x + dx, y + dy
            if math.abs(nx - ox) <= R and math.abs(ny - oy) <= R and not seen[id(nx, ny)] then
                local b = cell:getGridSquare(nx, ny, z)
                if trPassFreeSquare(b) and not trPassEdgeClosed(a, b, dx, dy) then
                    seen[id(nx, ny)] = true
                    local n = #qx + 1
                    qx[n], qy[n], qs[n], parent[n] = nx, ny, steps + 1, head
                end
            end
        end
        head = head + 1
    end
    local last = slideIdx or (not slideOnly and goalIdx) or nil
    if not last then return nil end
    local rev, i = {}, last
    while i and i > 1 do
        rev[#rev + 1] = { qx[i] + 0.5, qy[i] + 0.5 }
        i = parent[i]
    end
    local pts = {}
    for j = #rev, 1, -1 do pts[#pts + 1] = rev[j] end
    if slide then
        -- 마지막 점: 넘을 자리 칸 한가운데(물체 앞면에서 0.5칸, 클립 시작 거리와 거의 같다)
        if #pts == 0 then pts[1] = { ox + 0.5, oy + 0.5 } end
    else
        if #pts == 0 then return nil end
        while #pts > trSide.WALK_PTS do pts[#pts] = nil end
    end
    return { pts = pts, slide = slide }
end

local function trSideStart(zombie, k, plan, now, why)
    trSide.state[k] = { zombie = zombie, pts = plan.pts, i = 1, slide = plan.slide, t0 = now, t = now }
    zombie:setThumpTarget(nil)
    local p = plan.pts[#plan.pts]
    print("[Tracer] side move start zid=" .. tostring(zombie:getOnlineID()) .. " why=" .. why
        .. " kind=" .. (plan.slide and "slide" or "walk") .. " pts=" .. tostring(#plan.pts)
        .. " from=(" .. string.format("%.2f,%.2f", zombie:getX(), zombie:getY()) .. ")"
        .. " to=(" .. string.format("%.2f,%.2f", p[1], p[2]) .. ")"
        .. (plan.slide and (" dir=(" .. tostring(plan.slide.dx) .. "," .. tostring(plan.slide.dy) .. ")") or ""))
end

local function trSideEnd(zombie, k, st, why)
    trSide.state[k] = nil
    print("[Tracer] side move end (" .. why .. ") zid=" .. tostring(zombie:getOnlineID())
        .. " at=(" .. string.format("%.2f,%.2f", zombie:getX(), zombie:getY()) .. ")"
        .. " ms=" .. tostring(getTimestampMs() - st.t0))
end

-- 진행 중이면 true
local function trSideUpdate(zombie)
    local k = zkey(zombie)
    local st = trSide.state[k]
    if st and st.zombie ~= zombie then
        trSide.state[k] = nil
        st = nil
    end
    if not st then return false end
    local now = getTimestampMs()
    local target = zombie:getTarget()
    if not target or not instanceof(target, "IsoGameCharacter") then trSideEnd(zombie, k, st, "no target") return false end
    if zombie:isOnFloor() or zombie:isStaggerBack() or zombie:isKnockedDown() or zombie:isbFalling() then
        trSideEnd(zombie, k, st, "interrupted")
        return false
    end
    if now - st.t0 > trSide.MAX_MS then trSideEnd(zombie, k, st, "timeout") return false end
    local dt = now - st.t
    if dt > 100 then dt = 100 end
    st.t = now
    local step = trSide.SPEED * dt / 1000
    local x, y = zombie:getX(), zombie:getY()
    local fx, fy = 0, 0
    while step > 0 and st.i <= #st.pts do
        local p = st.pts[st.i]
        local dx, dy = p[1] - x, p[2] - y
        local d = math.sqrt(dx * dx + dy * dy)
        if d <= step then
            x, y = p[1], p[2]
            step = step - d
            st.i = st.i + 1
            if d > 0.001 then fx, fy = dx / d, dy / d end
        else
            fx, fy = dx / d, dy / d
            x, y = x + fx * step, y + fy * step
            step = 0
        end
    end
    zombie:setThumpTarget(nil)
    zombie:setX(x)
    zombie:setY(y)
    zombie:setLastX(x)
    zombie:setLastY(y)
    if fx ~= 0 or fy ~= 0 then zombie:setForwardDirection(fx, fy) end
    zombie:setVariable("bPathfind", false)
    zombie:setVariable("bMoving", true)
    if st.i <= #st.pts then return true end

    -- 도착
    local f = st.slide
    if not f then
        trSideEnd(zombie, k, st, "walk done")
        return false
    end
    local sq = zombie:getCurrentSquare()
    local z = sq and sq:getZ() or math.floor(zombie:getZ())
    local g = trSideSlideAt(getCell(), f.x, f.y, z, f.dx, f.dy, target)
    if not g then
        trSideEnd(zombie, k, st, "slide spot no longer valid")
        return false
    end
    local nearX, nearY, dist
    if f.dx ~= 0 then
        nearX, nearY = g.line, f.y + 0.5
        dist = (g.line - x) * f.dx
    else
        nearX, nearY = f.x + 0.5, g.line
        dist = (g.line - y) * f.dy
    end
    if dist < 0 then dist = 0 end
    trSideEnd(zombie, k, st, "slide")
    trPassStart(zombie, "HoodSlide", { nearX = nearX, nearY = nearY, dx = f.dx, dy = f.dy, dist = dist,
        maxS = g.maxS, width = g.depth, top = g.top })
    return true
end

Events.OnTick.Add(function()
    for k, st in pairs(trSide.state) do
        if not st.zombie or st.zombie:isDead() or getTimestampMs() - st.t0 > 5000 then
            trSide.state[k] = nil
        end
    end
end)

-- ── 트레이서: 옮겨 놓은 가구는 두드리지 않고 돌아간다 (12-06) ────────────────
-- 플레이어가 옮겨 놓은 가구는 엔진이 두드릴 대상으로 본다(IsoObject.getThumpableFor: isMovedThumpable 이면 자신).
-- 직선으로 달리다 부딪히면 IsoZombie.collideWith 가 thumpTarget 으로 잡고 경로를 지워(setPath2(nil)) 그 자리에서 두드린다.
-- 두드릴 대상으로 잡힌 그 틱에 바로 처리한다: 먼저 HoodSlide 판정을 주기와 상관없이 한 번 더 돌려
-- 넘을 수 있으면(낮고 깊이 2칸까지) 넘고, 못 넘으면(3칸 이상 깊음·너무 높음·뒤 공간 없음)
-- 두드리기를 풀고 경로 탐색으로 돌린다. 반환값 true = HoodSlide 가 시작됐다.
-- 가구로 완전히 막힌 곳에서 영영 못 들어가는 일이 없도록, 같은 가구로 DETOUR_MAX 번 돌려도
-- 다시 그 가구에 붙으면 DETOUR_GIVEUP_MS 동안은 바닐라대로 두드리게 둔다.
local trDetour = { state = {}, DETOUR_MAX = 3, DETOUR_GIVEUP_MS = 8000, skipLog = {} }

-- ── 트레이서: 경로 탐색 강제 유지 / 제자리 달리기 감지 (12-06) ──────────────
-- 엔진은 표적이 보일 때마다 pathToCharacter 를 다시 불러 "직선이 비었다"고 판단하면 bPathfind 를 끈다
-- (IsoGameCharacter.pathToAux). 직선 판정은 선 하나만 보므로 몸 폭으로는 걸리는 가구 모서리에서
-- 제자리 달리기가 된다(영상 22번 피크닉 테이블, 20번 철제 책상). 그래서
--   1) 우회를 걸면 HOLD_MS 동안 매 틱 bPathfind 를 다시 세워 경로 탐색 상태를 유지하고
--   2) 표적이 같은 층에 있는데 STUCK_MS 동안 STUCK_DIST 칸도 못 움직이면 우회를 건다.
local trRepath = { state = {}, STUCK_MS = 600, STUCK_DIST = 0.12, HOLD_MS = 1500, MIN_TARGET = 1.3 }

local function trRepathHold(zombie, k, target, now, why)
    local st = trRepath.state[k]
    if not st or st.zombie ~= zombie then
        st = { zombie = zombie }
        trRepath.state[k] = st
    end
    st.holdUntil = now + trRepath.HOLD_MS
    st.hx, st.hy = zombie:getX(), zombie:getY()
    st.t0, st.x0, st.y0 = now, st.hx, st.hy
    print("[Tracer] repath hold start zid=" .. tostring(zombie:getOnlineID()) .. " why=" .. why
        .. " state=" .. tostring(zombie:getCurrentActionContextStateName())
        .. " at=(" .. string.format("%.2f,%.2f", st.hx, st.hy) .. ")")
    zombie:pathToCharacter(target)
    zombie:setVariable("bPathfind", true)
    zombie:setVariable("bMoving", false)
end

local function trRepathUpdate(zombie)
    local k = zkey(zombie)
    local st = trRepath.state[k]
    if st and st.zombie ~= zombie then
        trRepath.state[k] = nil
        st = nil
    end
    if isClient() and zombie:isRemoteZombie() then return end
    local target = zombie:getTarget()
    if not target or not instanceof(target, "IsoGameCharacter") then
        trRepath.state[k] = nil
        return
    end
    local now = getTimestampMs()
    local zx, zy = zombie:getX(), zombie:getY()
    if st and st.holdUntil then
        if now < st.holdUntil then
            if not zombie:getVariableBoolean("bPathfind") then
                zombie:setVariable("bPathfind", true)
                zombie:setVariable("bMoving", false)
            end
            return
        end
        local mx, my = zx - st.hx, zy - st.hy
        print("[Tracer] repath hold end zid=" .. tostring(zombie:getOnlineID())
            .. " moved=" .. string.format("%.2f", math.sqrt(mx * mx + my * my))
            .. " state=" .. tostring(zombie:getCurrentActionContextStateName()))
        st.holdUntil = nil
        st.t0, st.x0, st.y0 = now, zx, zy
        return
    end
    -- 감지: 같은 층의 표적을 쫓아 걷거나 달리는 상태에서만 본다.
    -- 위층 표적은 벽에 부딪혀야 벽 오르기가 걸리므로 건드리지 않는다.
    local name = zombie:getCurrentActionContextStateName()
    local tx, ty = target:getX() - zx, target:getY() - zy
    local watch = (name == "walktoward" or name == "lunge" or name == "pathfind" or name == "idle")
        and not zombie:isOnFloor() and not zombie:isbFalling()
        and zombie:getThumpTarget() == nil
        and math.floor(target:getZ()) == math.floor(zombie:getZ())
        and not target:isClimbing()
        and not zombie:getVariableBoolean("TRWallUpActive")
        and not zombie:getVariableBoolean("TRClimbWallStarted")
        and tx * tx + ty * ty > trRepath.MIN_TARGET * trRepath.MIN_TARGET
    if not watch then
        trRepath.state[k] = nil
        return
    end
    if not st then
        trRepath.state[k] = { zombie = zombie, t0 = now, x0 = zx, y0 = zy }
        return
    end
    local dx, dy = zx - st.x0, zy - st.y0
    if dx * dx + dy * dy > trRepath.STUCK_DIST * trRepath.STUCK_DIST then
        st.t0, st.x0, st.y0 = now, zx, zy
        return
    end
    if now - st.t0 < trRepath.STUCK_MS then return end
    -- 가까이에 넘을 자리가 있으면 그쪽으로(맵 가구 모서리에 걸린 경우). 없으면 엔진 경로 탐색에 맡긴다.
    local plan = trSidePlan(zombie, target, true)
    if plan then
        st.t0, st.x0, st.y0 = now, zx, zy
        trSideStart(zombie, k, plan, now, "stuck")
        return
    end
    trRepathHold(zombie, k, target, now, "stuck " .. tostring(now - st.t0) .. "ms")
end

Events.OnTick.Add(function()
    for k, st in pairs(trRepath.state) do
        if not st.zombie or st.zombie:isDead() or getTimestampMs() - st.t0 > 30000 then
            trRepath.state[k] = nil
        end
    end
end)

local function trDetourUpdate(zombie, thumpTarget)
    local k = zkey(zombie)
    local st = trDetour.state[k]
    if st and st.zombie ~= zombie then
        trDetour.state[k] = nil
        st = nil
    end
    if not thumpTarget then return end
    if isClient() and zombie:isRemoteZombie() then return end
    -- 문·창문·벽·담장·바리케이드·차량은 바닐라 그대로
    if not instanceof(thumpTarget, "IsoObject") then return end
    if instanceof(thumpTarget, "IsoDoor") or instanceof(thumpTarget, "IsoWindow")
        or instanceof(thumpTarget, "IsoBarricade") or instanceof(thumpTarget, "IsoWindowFrame") then return end
    -- 12-06: 플레이어가 지은 가구(IsoThumpable)도 돌아간다. 영상 21번에서 지은 테이블을 17초 두드렸다.
    -- 지은 문·창문·벽·담장은 길을 막으려고 세운 것이므로 그대로 두드린다.
    local why
    if instanceof(thumpTarget, "IsoThumpable") then
        if thumpTarget:isDoor() or thumpTarget:isWindow() or thumpTarget:isWall()
            or thumpTarget:isHoppable() or thumpTarget:isTallHoppable() then why = "built door/window/wall/fence" end
    elseif not thumpTarget:isMovedThumpable() then
        why = "not moved furniture"
    end
    if why then
        if trDetour.skipLog[k] ~= thumpTarget then
            trDetour.skipLog[k] = thumpTarget
            local osq = thumpTarget:getSquare()
            print("[Tracer] detour not applied zid=" .. tostring(zombie:getOnlineID()) .. " reason=" .. why
                .. " thumpable=" .. tostring(instanceof(thumpTarget, "IsoThumpable"))
                .. " obj=" .. (osq and (tostring(osq:getX()) .. "," .. tostring(osq:getY()) .. "," .. tostring(osq:getZ())) or "?"))
        end
        return
    end
    local target = zombie:getTarget()
    if not target or not instanceof(target, "IsoGameCharacter") then return end

    local now = getTimestampMs()
    if not st or st.obj ~= thumpTarget then
        st = { zombie = zombie, obj = thumpTarget, t0 = now, count = 0 }
        trDetour.state[k] = st
    end
    if st.giveUpAt then
        if now - st.giveUpAt < trDetour.DETOUR_GIVEUP_MS then return end
        st.giveUpAt = nil
        st.count = 0
        st.t0 = now
    end
    -- 넘을 수 있는 가구면 넘는다(판정 주기 60ms 를 기다리지 않게 주기 기록을 지우고 바로 돌린다)
    trPass.scan[k] = nil
    if trPassTry(zombie) then return true end

    local sq = thumpTarget:getSquare()
    local at = sq and (tostring(sq:getX()) .. "," .. tostring(sq:getY()) .. "," .. tostring(sq:getZ())) or "?"
    if st.count >= trDetour.DETOUR_MAX then
        st.giveUpAt = now
        print("[Tracer] detour gave up, thumping furniture zid=" .. tostring(zombie:getOnlineID())
            .. " obj=" .. at .. " tries=" .. tostring(st.count))
        return
    end
    -- 옆으로 빠져 넘을 자리나, 빈 칸으로 표적까지 이어지는 길을 직접 찾는다
    local plan = trSidePlan(zombie, target, false)
    if not plan then
        st.giveUpAt = now
        print("[Tracer] detour found no way around, thumping furniture zid=" .. tostring(zombie:getOnlineID())
            .. " obj=" .. at)
        return
    end
    st.count = st.count + 1
    trSideStart(zombie, k, plan, now, "furniture obj=" .. at .. " try=" .. tostring(st.count))
    return true
end

-- 안전망: 좀비가 사라지거나 한동안 가구에 안 붙으면 표를 비운다
Events.OnTick.Add(function()
    local now = getTimestampMs()
    for k, st in pairs(trDetour.state) do
        if not st.zombie or st.zombie:isDead() or now - st.t0 > 30000 then
            trDetour.state[k] = nil
        end
    end
end)

-- ── 트레이서: 매 틱 적용기 ──────────────────────────────────────────────────
local function updateTracer(zombie)
    -- climbfence/climbwindow TR* 애님 노드 게이팅용 (매 틱 세팅)
    zombie:setVariable("KVTracer", true)

    -- 이속 배율: TR locomotion 노드(walktoward/lunge/pathfind + network 변형)의
    -- m_SpeedScale이 이 변수들을 읽는다. 재생배속=루트모션 이속이므로 이 값이
    -- 곧 이동속도. 바닐라 스프린터 0.80, 런지 0.90 기준 x1.2 배속.
    zombie:setVariable("TracerSpeed", 0.96)
    zombie:setVariable("TracerLungeSpeed", 1.08)

    -- 검증용 상태 기록(12-06): 아래 보정들이 돌기 전, 엔진이 남긴 그대로의 상태를 본다
    trWatchUpdate(zombie)

    -- 문 밀기 / 낮은 물체 넘기 진행 중(12-06): 1초 남짓한 동안은 밀치기·넘어짐을 받지 않고 끝까지 간다
    -- (물체 위나 문틀 한가운데에서 끊기면 그 자리에 낀다).
    if trPassUpdate(zombie) then
        trShove.state[zkey(zombie)] = nil
        zombie:setKnockedDown(false)
        zombie:setStaggerBack(false)
        return
    end
    -- 가구 옆으로 빠지는 중(12-06): 0.5초 안팎. 밀치기를 맞으면 그 틱에 풀린다.
    if trSideUpdate(zombie) then return end

    -- 밀치기/약한 피격 넉다운 면역 (브루트 keepstand와 동일 기법).
    -- 맨손 밀치기 크리티컬은 이 매 틱 해제만으론 프레임 순서에 따라 뚫리므로
    -- OnWeaponHitCharacter 핸들러(브루트 넉다운 면역 블록)가 판정 전에 크리티컬을 끈다.
    -- 엔진이 넉다운을 강한 피격과 구분하는 별도 플래그를 안 두므로
    -- 전체 넉다운 면역이 된다.
    -- 예외(12-05): 플레이어 밀치기는 trShove 가 일부러 넘어뜨린다. 그동안은 해제하지 않는다.
    if not trShoveUpdate(zombie) then
        zombie:setKnockedDown(false)
    end
    trStaggerUpdate(zombie)

    -- 크롤러 전환 차단(12-05): 무기에 맞을 때마다 1/30 확률로 becomeCrawler 가 서고
    -- (IsoZombie.shouldBecomeCrawler), 바닥에 눕는 순간 엔진이 기어다니는 좀비로 바꾼다
    -- (ZombieOnGroundState.execute). 예전엔 트레이서가 눕지 않아 묻혀 있던 플래그인데,
    -- 밀치기로 넘어지게 되면서 "맞은 적 있는 트레이서를 밀치면 크롤러가 되는" 경로가 열렸다.
    -- 이 이벤트는 같은 틱의 상태 실행보다 먼저 돌므로 여기서 지우면 전환 전에 막힌다.
    if zombie:isBecomeCrawler() then
        zombie:setBecomeCrawler(false)
        print("[Tracer] becomeCrawler cleared zid=" .. tostring(zombie:getOnlineID()))
    end

    -- 낙하 무력화: DoLand()가 fallTime>50이면 확률로 bHardFall을 세워 엎어짐
    -- 분기를 태운다. 매 틱 억제해 착지 후 즉시 추격을 잇는다.
    if zombie:getVariableBoolean("bHardFall") then
        zombie:setVariable("bHardFall", false)
    end
    -- 자연 낙하의 피해·죽은 척·걷기 불가를 되돌린다(12-06)
    trFallUpdate(zombie)

    -- 다리걸기(lunge) 공격 제거: 모드에 이미 있는 검증된 인프라 사용 -
    -- fenceLungePatched/windowLungePatched 노드는 NoLungeAttack==true 조건이
    -- 추가된(조건 수 우위로 바닐라 lunge 노드를 이기는) CheckAttack 이벤트
    -- 제거 변형이다. 스폰 직후부터
    -- 매 틱 세팅되므로 climb enter() 시점에 이미 true - 레이스 없음.
    zombie:setVariable("NoLungeAttack", true)

    -- 파쿠르 실패 0%: 스테이트 enter()가 확정한 outcome(lunge/fall/obstacle)을
    -- 매 틱 success로 덮어쓴다. ※주의: 이 덮어쓰기는 enter() '다음 틱'에야
    -- 반영되므로(enter 당일 틱의 애님 평가엔 늦음) lunge의 CheckAttack처럼
    -- 애님 초반에 터지는 이벤트는 이걸로 못 막는다 - 실측으로 다리걸기가
    -- 100% 발동했음. lunge 공격 억제는 위 NoLungeAttack이 전담하고, 이
    -- 블록은 트립/장애물 실패를 성공으로 전환하는 역할만 담당한다.
    -- 단 "falling"(반대편 바닥 없음)은 실패가 아니라 지형 낙하이므로 유지 -
    -- 덮어쓰면 허공에서 착지 모션이 재생된다.
    local state = zombie:getCurrentState()
    trWinDiveUpdate(zombie, state)
    if state == ClimbOverFenceState.instance() then
        if not zombie:isVariable("ClimbFenceOutcome", "falling") then
            zombie:setVariable("ClimbFenceOutcome", "success")
        end
    elseif state == ClimbThroughWindowState.instance() then
        if not zombie:isVariable("ClimbWindowOutcome", "falling") then
            zombie:setVariable("ClimbWindowOutcome", "success")
        end
    end

    -- 폴백: 충돌 이벤트를 놓치고 thump 상태로 들어간 경우에도 창문은 즉시
    -- 파괴한다 (다음 프레임 충돌 볼트 or climbwindow로 자연 연결).
    local thumpTarget = zombie:getThumpTarget()
    if thumpTarget and instanceof(thumpTarget, "IsoWindow")
        and not thumpTarget:isDestroyed() then
        thumpTarget:smashWindow()
    end

    if trLeapUpdate(zombie) then return end
    -- 밀쳐져 넘어졌거나 구르는 중에는 담장/벽 클라임 판정을 돌리지 않는다
    if trShove.state[zkey(zombie)] then return end
    -- 두드리기 전에: 잠기지 않은 문은 밀어 열고, 낮은 물체는 넘는다
    if trPassTry(zombie) then return end
    -- 옮겨 놓은 가구를 두드리려는 순간: 넘을 수 있으면 넘고 아니면 바로 돌아간다
    if trDetourUpdate(zombie, zombie:getThumpTarget()) then return end
    -- 제자리 달리기 감지와 우회 유지. 높은 담장 처리(아래)가 직진을 다시 세우면 그쪽이 이긴다.
    trRepathUpdate(zombie)
    updateTracerWallClimb(zombie)
    updateTracerWallUp(zombie)
end
-- ── 로치: 크롤 상태 유지 ─────────────────────────────────────────────────────
-- 상태가 풀려도 매 틱 복구.
-- 다른 크롤러 외형 모드와 같이 켰을 때의 호환 처리: 그 모드가 로치를 자기 크롤러로 다시 꾸미지 못하게
-- 그 모드의 표식(modData·애님 변수 FPZ*)을 지운다. 그 모드가 없으면 state 가 nil 이라 아무것도 하지 않는다.
local function blockForeignCrawl(zombie)
    local md = zombie:getModData()
    md["FPZTorsoChecked"] = true
    local state = md["FPZCrawlState"]
    if state == nil or md["KVCrawlCleared"] == state then return end
    md["KVCrawlCleared"] = state
    md["FPZTorso"] = nil
    md["FPZLegVar"] = nil
    zombie:setVariable("FPZTorso", false)
    zombie:setVariable("FPZLegL", false)
    zombie:setVariable("FPZLegR", false)
    -- wornItems 모드에서 getItemVisuals() 를 부르면 외형이 덮어써지므로 건드리지 않는다.
    local removed = 0
    if not zombie:isUsingWornItems() then
        local visuals = zombie:getItemVisuals()
        for i = visuals:size() - 1, 0, -1 do
            local iv = visuals:get(i)
            local t = iv and iv:getItemType()
            if t and string.find(tostring(t), "FPZ.Crawler", 1, true) == 1 then
                visuals:remove(i)
                removed = removed + 1
            end
        end
    end
    if removed > 0 then zombie:resetModelNextFrame() end
    print("[KVVariant] roach blocked external crawl state=" .. tostring(state)
        .. " removed=" .. tostring(removed) .. " wornMode=" .. tostring(zombie:isUsingWornItems()))
end

-- 로치 선회 (12-24): 바닐라 기어가는 좀비는 표적이 다른 방향(8방위)에 있으면 제자리에서 45도씩 돈다
-- (애님 변수 turndirection != "" -> turn 상태, CrawlingZombieTurnState 가 TurnComplete 이벤트로 한 칸 돌림).
-- 로치는 그 회전 클립을 6배속으로 돌려서 이벤트가 잘 안 맞아 수 초씩 제자리에서 파닥거렸다.
-- 이제 turn 노드는 기어가기 클립을 그대로 틀고(AnimSets/zombie-crawler/turn/roach_left·right.xml),
-- 여기서 소유 클라가 방향을 매 프레임 조금씩 돌린다. 앞으로 기면서 돌아 커브가 된다.
-- 같은 방위로 들어오면 turndirection 이 비어 바닐라가 이어받는다 (WalkTowardState 가 방향을 직접 맞춤).
local ROACH_TURN_RAD_PER_S = 2.6   -- 약 150도/초
local function roachSteer(zombie)
    if isClient() and zombie:isRemoteZombie() then return end
    local md = zombie:getModData()
    local td = zombie:getVariableString("turndirection")
    if td == nil or td == "" then
        if md["KVSteerT"] then
            print("[KVVariant] roach steer end zid=" .. tostring(zombie:getOnlineID()) .. " ms=" .. tostring(getTimestampMs() - (md["KVSteerT0"] or 0)))
            md["KVSteerT"], md["KVSteerT0"] = nil, nil
        end
        return
    end
    local tnow = getTimestampMs()
    local tx, ty
    local t = zombie:getTarget()
    if t then
        tx, ty = t:getX() - zombie:getX(), t:getY() - zombie:getY()
    else
        local pfb = zombie:getPathFindBehavior2()
        if pfb then tx, ty = pfb:getTargetX() - zombie:getX(), pfb:getTargetY() - zombie:getY() end
    end
    if not md["KVSteerT"] then
        md["KVSteerT0"] = tnow
        print("[KVVariant] roach steer start zid=" .. tostring(zombie:getOnlineID()) .. " turn=" .. tostring(td)
            .. " target=" .. tostring(t ~= nil) .. " state=" .. tostring(zombie:getCurrentActionContextStateName()))
    end
    local dt = math.min(tnow - (md["KVSteerT"] or tnow), 100) * getGameTime():getTrueMultiplier() / 1000
    md["KVSteerT"] = tnow
    if not tx or tx * tx + ty * ty < 0.0001 then return end
    local f = zombie:getForwardDirection()
    local a = math.atan2(f:getY(), f:getX())
    local d = math.atan2(ty, tx) - a
    while d > 3.14159265 do d = d - 6.2831853 end
    while d < -3.14159265 do d = d + 6.2831853 end
    local lim = ROACH_TURN_RAD_PER_S * dt
    if d > lim then d = lim elseif d < -lim then d = -lim end
    a = a + d
    zombie:setForwardDirection(math.cos(a), math.sin(a))
end

local function updateRoach(zombie)
    blockForeignCrawl(zombie)
    if not zombie:isCrawling() then
        zombie:toggleCrawling()
    end
    zombie:setFallOnFront(true)
    zombie:setCanWalk(false)
    -- 럼블러 폭발로 날아가는 중 (KnoxVariants/rumbler.lua). 공격하지 않는다
    if RUMB.roachUpdate and RUMB.roachUpdate(zombie) then return end
    roachSteer(zombie)

    -- 공격 패턴: 물기 대신 담장 런지의 다리걸기만 사용.
    -- 물기 데미지는 애님 오버라이드(roach_attack_success)에서
    -- AttackCollisionCheck 이벤트를 제거해 차단했고, 여기서 담장 런지와
    -- 동일한 효과 함수 attackFromWindowsLunge()를 호출한다. 함수 내부
    -- 게이트(lungeFallTimer 200 쿨다운, z/벽/문/창문 차단 검사, 좀비 오른손
    -- 본 1m 근접판정)가 스스로 제한하므로 공격 상태 동안 매 틱 호출해도
    -- 안전하다 - 손이 닿는 프레임에 정확히 한 번 걸린다.
    -- (AttackState는 IsoZombie OnZombieUpdate 배제 목록에 없어 매 틱 보장)
    local target = zombie:getTarget()
    if isLungeTarget(target)
        and zombie:getActionStateName() == "attack" then
        target:attackFromWindowsLunge(zombie)
    end
end

-- ── 적용기 본체 ───────────────────────────────────────────────────────────────
-- 종류는 persistentOutfitID 의 아웃핏 번호로 알아낸다(KnoxVariantId.kindOf).
-- 아웃핏 이름(getOutfitName)은 재사용된 좀비 객체에서 이전 좀비 것이 남아 일반 좀비를
-- 특좀으로 읽을 수 있어 쓰지 않는다. 옷 ID 는 패킷으로 바로 오므로 옷을 입기 전에도 판정된다.
local function outfitKind(zombie, md)
    return KnoxVariantId.kindOf(zombie)
end

-- ── 종류별 시각·청각 고정 (12-09 사용자 결정, 하드코딩) ─────────────────────────
-- 좀비의 sight/hearing 은 IsoZombie 필드라 Lua setter·getter 가 없다. DoZombieStats() 가 그때의
-- 샌드박스 값(ZombieLore.Sight / Hearing)을 읽어 채우므로, 이 좀비에 한해 샌드박스 값을 잠깐 바꾸고
-- DoZombieStats 를 부른 뒤 되돌린다 (server.lua spawnZombies 의 고능력 소환과 같은 방식).
-- 좀비 AI 는 소유 클라가 돌리므로 각 클라의 적용기에서 한다. 샌드박스 변경은 이 클라 로컬이고 바로 되돌린다.
-- 값: 시각 1 매의 눈 / 2 보통 / 3 잘 안 보임, 청각 1 귀신같이 / 2 보통 / 3 잘 안 들림. 없는 칸 = 서버 설정.
-- 인지(문 열기)는 고정하지 않는다. 기억·근력은 엔진이 좀비 생성 때 한 번만 정해(-1 일 때만) 여기서 못 바꾼다.
-- 엔진이 DoZombieStats 를 다시 부르면(재사용·기어가기 전환·비활성 전환) 서버 설정으로 돌아간다.
--   재사용은 KVVariantInit 이 풀려 다시 적용되고, 로치는 기어가기로 바뀐 뒤(updateRoach) 적용한다.
--   getter 가 없어 풀렸는지 감시할 수 없고, DoZombieStats 가 걸음 모양을 다시 뽑아 주기 재적용은 하지 않는다.
local SENSES = {
    banshee = { sight = 3, hearing = 1 },   -- 잘 안 보임 / 귀신같이 들림
    roach   = { sight = 2, hearing = 2 },   -- 보통 / 보통
    tracer  = { sight = 1, hearing = 1 },   -- 매의 눈 / 귀신같이 들림
    brute   = { sight = 2, hearing = 1 },   -- 보통 / 귀신같이 들림
    slammer = { sight = 1, hearing = 2 },   -- 매의 눈 / 보통
    rumbler = { sight = 2, hearing = 1 },   -- 보통 / 귀신같이 들림
    cultist = { sight = 3, hearing = 1 },   -- 잘 안 보임 / 귀신같이 들림. 쥐 장판이 깔린 동안은 cultist.lua 가 따로 찾아낸다
    scorpia = { sight = 1, hearing = 2 },   -- 매의 눈 / 보통
}
local VAR_SENSES = "KVSensesInit"

local function applySensesOnce(zombie, kind)
    if zombie:getVariableBoolean(VAR_SENSES) then return end
    local s = SENSES[kind]
    if not s then
        zombie:setVariable(VAR_SENSES, true)
        return
    end
    if kind == "roach" and not zombie:isCrawling() then return end   -- toggleCrawling 의 DoZombieStats 뒤에
    local so = getSandboxOptions()
    local oSight = so:getOptionByName("ZombieLore.Sight"):getValue()
    local oHear  = so:getOptionByName("ZombieLore.Hearing"):getValue()
    if s.sight then so:set("ZombieLore.Sight", s.sight) end
    if s.hearing then so:set("ZombieLore.Hearing", s.hearing) end
    local ok, err = pcall(function() zombie:DoZombieStats() end)
    so:set("ZombieLore.Sight", oSight)
    so:set("ZombieLore.Hearing", oHear)
    zombie:setVariable(VAR_SENSES, true)
    print("[KVVariant] senses kind=" .. tostring(kind) .. " sight=" .. tostring(s.sight or ("server:" .. oSight))
        .. " hearing=" .. tostring(s.hearing or ("server:" .. oHear)) .. " ok=" .. tostring(ok)
        .. (ok and "" or (" err=" .. tostring(err))) .. " zid=" .. tostring(zombie:getOnlineID())
        .. " walk=" .. tostring(zombie:getWalkType()) .. " speedType=" .. tostring(zombie:getSpeedType()))
end

local function applyVariant(zombie)
    local md = zombie:getModData()
    local curZid = zombie:getOnlineID()
    local kind = outfitKind(zombie, md)
    if not kind then
        -- 특좀이 아니다. 예전 표식이 남아 있으면(이전 버전 세이브의 시체 modData 등) 지운다.
        if md["KVVariant"] then
            print("[KVVariant] cleared legacy mark kind=" .. tostring(md["KVVariant"])
                .. " outfit=" .. tostring(zombie:getOutfitName()) .. " pid=" .. tostring(zombie:getPersistentOutfitID())
                .. " zid=" .. tostring(curZid))
            md["KVVariant"] = nil
            md["KVVariantSummoner"] = nil
            md["KVVariantZid"] = nil
            zombie:setVariable("KVVariantInit", false)
        end
        return
    end
    local summoner = KnoxVariantId.summonerOf(zombie)
    if md["KVVariant"] ~= kind then
        if md["KVVariant"] then
            print("[KVVariant] kind changed " .. tostring(md["KVVariant"]) .. " -> " .. kind
                .. " zid=" .. tostring(curZid))
        end
        zombie:setVariable("KVVariantInit", false)   -- 올바른 종류로 (재)초기화
    end
    -- 클라 로컬 캐시: isTracer·이름표가 modData만 보면 되게 매 틱 아웃핏 값으로 맞춘다.
    -- 소환자 표가 늦게 도착해도(MP 접속 직후) 다음 틱에 이름이 채워진다.
    md["KVVariant"] = kind
    md["KVVariantSummoner"] = summoner
    md["KVVariantZid"] = curZid
    -- BLT 선제 차단: 패스 도중에 새로 스폰된 특좀은 KnoxCompat의 패스 시작
    -- 스캔을 놓치므로, 여기서 매 틱 도장을 갱신해 사각을 없앤다(modData 3필드
    -- 쓰기라 비용은 무시 가능). BLT 미설치 시 bltGen이 nil이라 no-op.
    if KnoxCompat and KnoxCompat.bltStamp then
        KnoxCompat.bltStamp(zombie)
    end
    guardStats(zombie, kind)                           -- 최후 방어선(사후 복구)
    if not zombie:getVariableBoolean("KVVariantInit") then
        initVariant(zombie, kind)
        zombie:setVariable(VAR_SENSES, false)          -- (재)초기화 뒤 시각·청각 다시 고정
        -- 재적용은 initVariant의 초기 체력(샌드박스 설정값)을 다시 씌우므로,
        -- 그동안 입은 전투 피해가 회복돼버린다. 마지막 정상 스냅샷이 더 낮으면
        -- 그 값으로 되돌려 피해를 보존한다(최초 초기화 시엔 스냅샷이 없다).
        local lastHP = _hpSnap[zkey(zombie)]
        if lastHP and lastHP < zombie:getHealth() then
            zombie:setHealth(lastHP)
        end
        _a.pokeTag(zombie)                             -- 소환/부활 직후 잠깐 표기
    end
    _a.pokeTagOnHover(zombie)                          -- 조준+마우스 올림
    if zombie:isAttacking() then                       -- 나를 공격 중일 때
        local t = zombie:getTarget()
        if t and instanceof(t, "IsoPlayer") and t:isLocalPlayer() then
            _a.pokeTag(zombie)
        end
    end
    logDressOnce(zombie, kind, md)
    applyFixedSkin(zombie, kind, md)
    stripVisualsOnce(zombie, kind, md)
    if NO_TRIP_KIND[kind] then logTripOnce(zombie, kind) end
    if kind == "banshee" then
        banshee.update(zombie)
    elseif kind == "brute" then
        updateBrute(zombie)
    elseif kind == "roach" then
        updateRoach(zombie)
    elseif kind == "tracer" then
        updateTracer(zombie)
    elseif kind == "slammer" then
        updateSlammerThump(zombie)
    elseif kind == "rumbler" then
        if RUMB.clientUpdate then RUMB.clientUpdate(zombie) end
    elseif kind == "cultist" then
        cultist.update(zombie)
    elseif kind == "scorpia" then
        scorpia.update(zombie)
    end
    applySensesOnce(zombie, kind)                      -- 종류별 갱신(로치 기어가기 전환) 뒤에
end
Events.OnZombieUpdate.Add(applyVariant)

-- 죽을 때 로컬 캐시만 정리한다. 시체·강령술 부활의 특좀 유지는 아웃핏이 담당한다.
Events.OnZombieDead.Add(function(zombie)
    -- 넘어짐 방지 변수는 애님 변수라 죽은 좀비 객체가 재사용될 때 남지 않게 지운다
    -- (강령술 부활 특좀은 initVariant 가 다시 세운다).
    if zombie:getVariableBoolean("KVNoTrip") then
        zombie:setVariable("KVNoTrip", false)
    end
    if zombie:getVariableBoolean(SLAM.VAR_THUMP) then
        zombie:setVariable(SLAM.VAR_THUMP, false)
    end
    local k = zkey(zombie)
    _slamThumpLogged[k] = nil
    _tripSeen[k] = nil
    _hpSnap[k] = nil                 -- 이름표(_showTags)는 renderTags 가 사망 시 스스로 지운다
end)

-- ═══════════════════════════════════════════════════════════════════════════
--  네임태그: 특수좀비 머리 위 표기
--  트리거(각 100프레임 페이드): ① 소환/부활 직후  ② 조준 중 마우스 올림
--  ③ 좀비가 로컬 플레이어 공격  ④ 좀비를 타격
--  표기: 소환자가 있으면 "%1의 %2" ("홍길동의 브루트"), 없으면 이름만.
-- ═══════════════════════════════════════════════════════════════════════════
local TAG_TTL = 300

local NAME_KEY = {
    banshee = "IGUI_KnoxVariants_name_banshee",
    brute    = "IGUI_KnoxVariants_name_brute",
    roach    = "IGUI_KnoxVariants_name_roach",
    sprinter = "IGUI_KnoxVariants_name_sprinter",
    tracer   = "IGUI_KnoxVariants_name_tracer",
    slammer  = "IGUI_KnoxVariants_name_slammer",
    rumbler  = "IGUI_KnoxVariants_name_rumbler",
    cultist  = "IGUI_KnoxVariants_name_cultist",
    scorpia  = "IGUI_KnoxVariants_name_scorpia",
}

local TAG_COLOR = {
    brute    = {255, 0, 0},
    banshee = {139, 0, 81},
    roach    = {181, 101, 29},
    sprinter = {255, 165, 0},
    tracer   = {0, 200, 180},   -- 파쿠르 테마 청록
    slammer  = {230, 200, 0},   -- 중장비 노랑
    rumbler  = {160, 190, 70},  -- 고름 황록
    cultist  = {150, 40, 60},   -- 검붉은 피
    scorpia  = {225, 212, 175}, -- 뼈 상아색
}

local _showTags = {}     -- [onlineID] = { zombie=, ttl=, tdo=TextDrawObject }

-- 서버 샌드박스 스위치.
-- 사용 시점에 읽는다 (SandboxVars는 파일 로드 시점엔 비어있음).
local function nameTagEnabled(zombie)
    return SandboxVars.KnoxVariants.NameTag
end

-- 월드좌표 -> 화면좌표 (줌 보정 포함)
local function screenXY(zombie, offY)
    local sx = IsoUtils.XToScreen(zombie:getX(), zombie:getY(), zombie:getZ(), 0)
    local sy = IsoUtils.YToScreen(zombie:getX(), zombie:getY(), zombie:getZ(), 0)
    sx = sx - IsoCamera.getOffX() - zombie:getOffsetX()
    sy = sy - IsoCamera.getOffY() - zombie:getOffsetY() - offY
    local zoom = getCore():getZoom(0)
    return sx / zoom, sy / zoom
end

local function pokeTag(zombie)
    if not nameTagEnabled(zombie) then return end
    local zid = zkey(zombie)
    local t = _showTags[zid]
    if t then
        t.ttl = TAG_TTL
        t.zombie = zombie
    else
        _showTags[zid] = { zombie = zombie, ttl = TAG_TTL }
    end
end
_a.pokeTag = pokeTag

local function tagText(kind, summoner)
    local name = getText(NAME_KEY[kind] or NAME_KEY.roach)
    if summoner and summoner ~= "" then
        return getText("IGUI_KnoxVariants_tag_owned", summoner, name)
    end
    return name
end

-- 트리거 ②: 조준 중 마우스 올림 (applyVariant에서 특수좀비에 한해 호출)
local function pokeTagOnHover(zombie)
    local player = getPlayer()
    -- B42 는 IsAiming -> isAiming (IsoPlayer.java:3859). B41 이름이면 매 틱 nil 호출
    if not player or not player:isAiming() then return end
    if not zombie:isAlive() or not player:CanSee(zombie) then return end
    local zx, zy = screenXY(zombie, 90)
    local mx, my = getMouseX(), getMouseY()
    if math.abs(zx - mx) < 15 and math.abs(zy - my) < 30 then
        pokeTag(zombie)
    end
end
_a.pokeTagOnHover = pokeTagOnHover

-- 트리거 ④: 타격 시
Events.OnWeaponHitCharacter.Add(function(attacker, target, _weapon, _damage)
    if not instanceof(target, "IsoZombie") then return end
    if not (attacker and instanceof(attacker, "IsoPlayer") and attacker:isLocalPlayer()) then return end
    if target:getModData()["KVVariant"] then
        pokeTag(target)
    end
end)

-- 렌더: OnTick에서 배치드로우, ttl로 페이드아웃
-- Viewpoint 1·3인칭에서는 screenXY(아이소 화면 좌표)가 3D 화면과 안 맞는다. 띄울 자리를 KnoxVariantsVP.tagAsk 로 내놓고,
-- 호환 모드의 자바가 KnoxVariantsVP.tagPos 에 화면 좌표를 채워 주면 그 자리에 그린다. 좌표가 없으면(호환 모드 없음) 그리지 않는다.
local TAG_POS_FRESH_MS = 250
local function renderTags()
    local player = getPlayer()
    local persp = KnoxVariantsView.isPerspective()
    local ask, pos, nowMs = nil, nil, nil
    if persp then
        ask, pos, nowMs = {}, KnoxVariantsVP.tagPos, getTimestampMs()
        if pos and (not pos.at or nowMs - pos.at > TAG_POS_FRESH_MS) then pos = nil end
    elseif KnoxVariantsVP.tagAsk then
        KnoxVariantsVP.tagAsk = nil
    end
    for zid, t in pairs(_showTags) do
        local zombie = t.zombie
        local kind, summoner = nil, nil
        if zombie and player and t.ttl > 0
            and zombie:isAlive() and player:CanSee(zombie) then
            kind   = zombie:getModData()["KVVariant"]
            summoner = zombie:getModData()["KVVariantSummoner"]
        end
        if kind then
            local sx, sy = nil, nil
            if persp then
                local id = tostring(zid)
                ask[#ask + 1] = { id = id, x = zombie:getX(), y = zombie:getY(), z = zombie:getZ() }
                local p = pos and pos[id]
                if p then sx, sy = p.sx, p.sy end
            else
                sx, sy = screenXY(zombie, 190)
            end
            if sx and sy then
                t.tdo = t.tdo or TextDrawObject.new()
                local c = TAG_COLOR[kind] or {255, 255, 255}
                local a = t.ttl / TAG_TTL
                t.tdo:setDefaultColors(c[1] / 255, c[2] / 255, c[3] / 255, a)
                t.tdo:setOutlineColors(0, 0, 0, a)
                t.tdo:ReadString(UIFont.Medium, tagText(kind, summoner), -1)
                t.tdo:AddBatchedDraw(sx, sy - t.tdo:getHeight(), true)
            end
            t.ttl = t.ttl - 1
        else
            _showTags[zid] = nil
        end
    end
    if persp then KnoxVariantsVP.tagAsk = { at = nowMs, n = #ask, list = ask } end
end
Events.OnTick.Add(renderTags)

return _a
