--- KnoxVariantId -- 특수좀비(변종) 정체성 = 전용 아웃핏 (B42)
---
--- [왜 아웃핏인가]
---   B42 는 좀비가 청크 밖으로 나가 가상화되면 modData 를 버린다
---   (ZombiePopulationManager.n_addZombie 인자에 modData 가 없음). 남는 건 위치·방향·
---   persistentOutfitID·상태 플래그·경로 목표뿐이다. 그래서 modData 표식은 청크를 한 번
---   나갔다 오면 사라지고, 옷 ID + 거리로 되살리던 예전 추적은 옷 ID 충돌(변형 번호 1~500)로
---   호드 좀비를 특좀으로 둔갑시켰다.
---   persistentOutfitID 의 아웃핏 번호는 가상화·서버 재시작(인구 세이브)·시체(IsoDeadBody 가
---   보관, reanimate 가 그대로 복사)·MP 패킷(ZombiePacket.outfitId)을 모두 통과한다.
---   -> media/clothing/clothing.xml 의 KnoxVariant_<슬롯> 아웃핏을 입은 좀비 = 그 종류의 특좀.
---
--- [슬롯 이름은 영구 고정]
---   아웃핏 번호는 저장되지 않고 기동마다 이름 정렬 순으로 다시 매겨진다
---   (PersistentOutfits.initOutfitList). 이름을 바꾸거나 추가·삭제하면 살아있는 월드의 좀비가
---   다른 아웃핏으로 밀린다. 종류 대응은 아래 SLOT_KIND 표로만 바꾼다. 아이템 구성은 자유.
---
--- [소환자 = 옷 ID 의 변형 번호]
---   persistentOutfitID = 성별비트(0x80000000) | 아웃핏번호<<16 | 모자비트(32768) | 변형번호(1~500).
---   변형 번호는 옷 무작위 시드일 뿐이라(고정 복장은 TINT 색만 바뀜) 소환자 번호로 쓴다.
---   서버가 글로벌 ModData SUMMONER_KEY 에 번호 -> 이름 표를 두고 클라에 전송한다.
---   변형 번호 1 은 "소환자 없음" 예약. 500 을 넘으면 가장 오래된 번호를 재사용한다.
---   Kahlua 에 비트 연산이 없고 % 는 0 쪽 절삭이라(KahluaThread OP_MOD) floor 로 직접 나눈다.

KnoxVariantId = KnoxVariantId or {}
local M = KnoxVariantId

M.OUTFIT_PREFIX = "KnoxVariant_"
M.SLOT_KIND = {
    ["01"] = "banshee",
    ["02"] = "brute",      -- 기본: [J&G] SWAT Uniform 진압복 (모드 필요)
    ["03"] = "roach",
    ["04"] = "tracer",
    ["05"] = "slammer",
    ["06"] = "sprinter",
    ["07"] = "brute",      -- 폴백: 바닐라 진압경찰 복장 (SWAT 모드가 없을 때)
    ["08"] = "rumbler",    -- 예비 슬롯이었다 (이름은 그대로라 아웃핏 번호가 안 밀린다)
    ["09"] = "cultist",    -- 역병의사 복장 (아웃핏은 12-23 부터 있었다. 이름은 그대로라 아웃핏 번호가 안 밀린다)
    ["10"] = "scorpia",    -- 등에서 척추뼈 줄(스파이크)이 자란 여성 변이체
}

-- 다른 모드 아이템을 입는 아웃핏의 폴백. items 중 하나라도 스크립트에 없으면 slot 아웃핏으로 소환한다.
-- 판정은 아이템 스크립트 존재로 한다(모드 id 표기가 빌드마다 달라질 수 있어 id 는 로그로만 남긴다).
-- [J&G] SWAT Uniform 은 KATTAJ1_ClothesCore 를 require 하므로 SWAT 아이템이 있으면 둘 다 켜진 것이다.
-- 두 아웃핏 모두 SLOT_KIND 에 있어 이미 소환된 특좀은 어느 쪽이든 브루트로 판별된다.
M.OUTFIT_FALLBACK = {
    brute = {
        slot  = "07",
        mods  = { "[J&G] SWAT Uniform", "KATTAJ1_ClothesCore" },
        items = {
            "Base.SWAT_Helmet_Rook_FaceShield",
            "Base.SWAT_Balaclava",
            "Base.SWAT_Jacket",
            "Base.SWAT_LightVest",
            "Base.SWAT_ShoulderPads_Patriot",
            "Base.SWAT_Elbow_Pads",
            "Base.SWAT_Gloves",
            "Base.SWAT_Pants_Tuck",
            "Base.SWAT_Thigh_Pads",
            "Base.SWAT_KneePads_Defender",
            "Base.SWAT_Boots",
        },
    },
}

-- 종류 -> 기본 슬롯 (폴백 슬롯은 제외)
M.KIND_SLOT = {}
for slot, kind in pairs(M.SLOT_KIND) do
    local fb = M.OUTFIT_FALLBACK[kind]
    if not (fb and fb.slot == slot) then M.KIND_SLOT[kind] = slot end
end

-- ── 부활 아웃핏 (강령술로 일어난 특좀) ────────────────────────────────────────
-- 강령술로 일어난 특좀은 예외 없이 이 아웃핏으로 옷 ID 를 바꾼다(KnoxVariantRisenServer.lua).
-- 옷 ID 는 가상화(청크 언로드)·서버 재시작·시체 끌기를 모두 통과하는 유일한 정보라서
-- "이미 한 번 죽은 특좀"과 "아직 남은 옷"을 여기에 담는다. modData·입은 옷·wasFakeDead 는 가상화에서 사라진다.
--   · 이름 KnoxVariant_<base>_<비트> : i 번째 비트 = parts[i] 를 아직 입고 있음(1)
--   · 아이템 = 기본 아웃핏(from)에서 비트가 0 인 묶음을 뺀 것. body 는 가져갈 수 없는 것(몸 메시·붕대)이라 항상 입는다.
--   · 묶음에 옷이 여럿이면(브루트) 하나라도 가져갔을 때 묶음 전체를 뺀다. 가져간 옷이 다시 생기지 않게.
--   · 부활 아웃핏이면 처치 보상은 없다.
-- 이름은 fullType 이 아니라 의류 XML 이름(ClothingItem)이다. clothing.xml 과 같아야 한다.
-- 슬롯 이름이 바뀌거나 추가·삭제되면 아웃핏 번호가 밀린다 -> 새 월드에서만 바꾼다 (파일 머리 주석).
M.RISEN_DEFS = {
    { base = "R01", kind = "banshee", from = "01",
        body = { "Bandage_Head_Blood", "Bandage_Neck_Blood", "Bandage_LeftUpperArm_Blood", "Bandage_LeftLowerArm",
            "Bandage_LeftHand_Blood", "Bandage_RightUpperArm", "Bandage_RightLowerArm_Blood", "Bandage_RightHand",
            "Bandage_LeftLowerLeg_Blood", "Bandage_LeftFoot", "Bandage_RightLowerLeg", "Bandage_RightFoot_Blood" },
        parts = { { "Gown_Hospital" } } },
    -- 브루트: 옷이 많아 네 묶음으로 나눈다 (머리 / 상체 / 하체 / 손발). 기본(SWAT) 02 와 폴백(바닐라) 07 이 따로다.
    { base = "R02", kind = "brute", from = "02", body = {}, parts = {
        { "SWAT_Helmet_Rook_FaceShield", "SWAT_Balaclava", "IceHockeyNeckGuard" },
        { "SWAT_Jacket", "SWAT_LightVest", "SWAT_ShoulderPads_Patriot", "SWAT_Elbow_Pads" },
        { "SWAT_Pants_Tuck", "SWAT_Thigh_Pads", "SWAT_KneePads_Defender" },
        { "SWAT_Gloves", "SWAT_Boots" } } },
    -- _Right_·_R_ 는 아웃핏에 없지만 왼쪽을 입힐 때 엔진이 짝으로 붙인다 (m_SpawnWith)
    { base = "R07", kind = "brute", from = "07", body = {}, parts = {
        { "Hat_RiotHelmet" },
        { "Shirt_PoliceBlue", "Vest_BulletPolice", "ElbowPad_Left_Tactical", "ElbowPad_Right_Tactical" },
        { "Trousers_Police", "Holster_Black", "ShinKneeGuard_L_Protective", "ShinKneeGuard_R_Protective" },
        { "Gloves_LeatherGlovesBlack", "Socks_Heavy", "Shoes_BlackBoots" } } },
    { base = "R03", kind = "roach", from = "03", body = { "Knox_RoachTorso_M", "Knox_RoachTorso_F" }, parts = {
        { "Tshirt_DefaultTEXTURE" }, { "Knox_RoachVest" }, { "Hat_HardHat" }, { "Knox_RoachRespirator" }, { "Bag_Satchel" } } },
    { base = "R04", kind = "tracer", from = "04", body = {}, parts = {
        { "Knox_TracerTiedSuit" }, { "Vest_DefaultTEXTURE" }, { "Socks_Long_White" }, { "Shoes_TrainerTINT" }, { "Bag_SheetSlingBag" } } },
    { base = "R05", kind = "slammer", from = "05", body = { "Knox_MuscleUpper_M", "Knox_SlammerBody_M" }, parts = {
        { "Trousers_Denim" }, { "Knox_SlammerGasMask" } } },
    { base = "R06", kind = "sprinter", from = "06", body = {}, parts = {
        { "Trousers_Shellsuit_Teal" }, { "Jacket_Shellsuit_Teal" }, { "Bag_LeatherWaterBag" }, { "Shoes_TrainerTINT" } } },
    -- 컬티스트 body = 파인 눈, 기도할 때 보이는 쥐 모형
    { base = "R09", kind = "cultist", from = "09", body = { "Knox_CultistEyes_M", "Knox_CultistEyes_F", "Knox_CultistRats" }, parts = {
        { "Knox_CultistHat" }, { "Knox_CultistHoodMask" }, { "Knox_CultistCape" }, { "Knox_CultistCoat" },
        { "Knox_CultistCassock" }, { "Trousers_Suit" }, { "Gloves_FingerlessLeatherGloves_Black" }, { "Shoes_CowboyBoots_Black" } } },
    -- 스콜피아 body = 겉뼈·턱뼈·하박 뼈날, 등의 스파이크
    { base = "R10", kind = "scorpia", from = "10", body = { "Knox_SpikeBody_F", "Knox_Spike_F" }, parts = {
        { "Knox_SpikeTrousers" }, { "Necklace_Choker_Bone" }, { "Gloves_BoneGloves" }, { "Shoes_CowboyBoots_Fancy" } } },
}
M.RISEN_SLOT = {}   -- [부활 슬롯] = 종류
M.RISEN_INFO = {}   -- [부활 슬롯] = { def = RISEN_DEFS 한 줄, bits = "0110" }

local function bitCombos(n)
    local out = { "" }
    for _ = 1, n do
        local nxt = {}
        for i = 1, #out do
            nxt[#nxt + 1] = out[i] .. "0"
            nxt[#nxt + 1] = out[i] .. "1"
        end
        out = nxt
    end
    return out
end

for d = 1, #M.RISEN_DEFS do
    local def = M.RISEN_DEFS[d]
    local combos = bitCombos(#def.parts)
    for i = 1, #combos do
        local slot = def.base .. "_" .. combos[i]
        M.SLOT_KIND[slot] = def.kind
        M.RISEN_SLOT[slot] = def.kind
        M.RISEN_INFO[slot] = { def = def, bits = combos[i] }
    end
end

--- 부활 슬롯을 고른다. slot = 죽을 때의 슬롯("02", "R02_1010" ...), 모르면 nil. worn = 지금 입은 의류 이름 집합,
--- died = 죽는 순간 입고 있던 의류 이름 집합(없으면 nil). 묶음은 죽을 때 입고 있던 것이 전부 남아 있을 때만 1 이다.
--- 이미 부활한 특좀이면 예전에 빠진 묶음은 다시 1 이 되지 않는다. 반환: 슬롯, 다 남지 않은 옷 이름 목록
function M.risenSlotFor(kind, slot, worn, died)
    local prev = slot and M.RISEN_INFO[slot]
    local def = prev and prev.def.kind == kind and prev.def or nil
    for d = 1, #M.RISEN_DEFS do
        local e = M.RISEN_DEFS[d]
        if not def and e.kind == kind and e.from == slot then def = e end
    end
    if not def then
        for d = #M.RISEN_DEFS, 1, -1 do
            if M.RISEN_DEFS[d].kind == kind then def = M.RISEN_DEFS[d] end
        end
        prev = nil
    end
    if not def then return nil, {} end
    local bits, gone = "", {}
    for i = 1, #def.parts do
        local has, all = false, true
        for _, name in ipairs(def.parts[i]) do
            if worn[name] then
                has = true
            elseif not died or died[name] then
                all = false
                gone[#gone + 1] = name
            end
        end
        local was = not prev or string.sub(prev.bits, i, i) == "1"
        bits = bits .. ((has and all and was) and "1" or "0")
    end
    return def.base .. "_" .. bits, gone
end

--- 부활 슬롯이 입는 의류 이름 집합 (부활 슬롯이 아니면 nil)
function M.risenClothing(slot)
    local info = slot and M.RISEN_INFO[slot]
    if not info then return nil end
    local s = {}
    for _, name in ipairs(info.def.body) do s[name] = true end
    for i = 1, #info.def.parts do
        if string.sub(info.bits, i, i) == "1" then
            for _, name in ipairs(info.def.parts[i]) do s[name] = true end
        end
    end
    return s
end

--- 착용 목록(WornItems) -> 의류 이름 배열
function M.wornNames(worn)
    local out = {}
    for i = 0, (worn and worn:size() or 0) - 1 do
        local it = worn:getItemByIndex(i)
        local name = it and it:getClothingItemName()
        if name then out[#out + 1] = name end
    end
    return out
end

-- 성별 고정 (addZombiesInOutfit femaleChance, 0~100). 없으면 50.
M.FEMALE_CHANCE = {
    banshee = 100,   -- 전신화상 환자 (환자복 + 전신 붕대)
    slammer  = 0,     -- 근육 상체 + 청바지 (남성 몸 전용 외형)
    roach    = 0,     -- 공사장 인부 (피투성이 남성 피부 + 남성 몸통 크롤러 메시만 맞춤)
    tracer   = 0,     -- 탈옥수 (남성 몸 UV 전신 문신 피부)
    rumbler  = 0,     -- 전신 전용 메시 (남성 몸 기준)
    cultist  = 100,   -- 역병의사 (동작 클립·코트 자락·쥐 모형을 여성 몸 기준으로 맞춤)
    scorpia  = 100,   -- 겉뼈·스파이크 메시와 피부를 여성 몸에만 맞춤
}

M.SUMMONER_KEY  = "KnoxVariantSummoners"
M.NO_SUMMONER   = 1
M.MAX_SUMMONER  = 500

local PREFIX_LEN = string.len(M.OUTFIT_PREFIX)

function M.log(msg)
    print("[KnoxVariants][VariantId] " .. tostring(msg))
end

-- ── 종류 판별 ────────────────────────────────────────────────────────────────

--- 아웃핏 이름 -> 종류 (특좀 아웃핏이 아니면 nil)
function M.kindOfOutfitName(name)
    if type(name) ~= "string" then return nil end
    if string.sub(name, 1, PREFIX_LEN) ~= M.OUTFIT_PREFIX then return nil end
    return M.SLOT_KIND[string.sub(name, PREFIX_LEN + 1)]
end

--- persistentOutfitID -> 아웃핏 번호 (성별 비트 제거, 상위 16비트). 0/비숫자는 nil
function M.outfitIndexOf(pid)
    if type(pid) ~= "number" or pid == 0 then return nil end
    local p = pid
    if p < 0 then p = p + 4294967296 end                  -- 성별 비트가 켜진 음수 pid
    if p >= 2147483648 then p = p - 2147483648 end
    return math.floor(p / 65536)
end

--- 아웃핏 번호 -> 종류 표. PersistentOutfits.initOutfitList 는 여성 아웃핏을 이름순으로
--- 먼저 번호 매기므로(0..F-1), getAllOutfits(true)(같은 이름순 정렬) 의 위치가 곧 번호다.
--- KnoxVariant_* 는 여성·남성 양쪽에 다 있어 남성 좀비도 같은 번호를 쓴다.
--- 목록이 아직 없으면 nil (다음 호출 때 다시 만든다).
M._indexKind = nil
local function indexKindTable()
    if M._indexKind then return M._indexKind end
    local ok, list = pcall(getAllOutfits, true)
    if not ok or not list or list:size() == 0 then return nil end
    local t, n = {}, 0
    local slotOf, indexOf = {}, {}
    for i = 0, list:size() - 1 do
        local name = list:get(i)
        local kind = M.kindOfOutfitName(name)
        if kind then
            t[i] = kind
            n = n + 1
            local slot = string.sub(name, PREFIX_LEN + 1)
            slotOf[i] = slot
            indexOf[slot] = i
        end
    end
    M._indexKind = t
    M._indexSlot = slotOf
    M._slotIndex = indexOf
    M.log("outfit index table built variants=" .. n .. " female=" .. list:size())
    return t
end

--- persistentOutfitID -> 슬롯 이름("03", "R03_10" ...). 특좀이 아니거나 표가 없으면 nil
function M.slotOfPid(pid)
    local idx = M.outfitIndexOf(pid)
    if not idx or not indexKindTable() then return nil end
    return M._indexSlot[idx]
end

--- 강령술로 일어난 특좀의 옷 ID 인가 (부활 아웃핏)
function M.isRisenPid(pid)
    local slot = M.slotOfPid(pid)
    return slot ~= nil and M.RISEN_SLOT[slot] ~= nil
end

--- 슬롯 + 성별 + 변형 번호(소환자 번호) -> 옷 ID. 모자 탈락 비트는 끈다. 표가 없으면 nil
function M.pidForSlot(slot, female, variant)
    if not indexKindTable() then return nil end
    local idx = M._slotIndex[slot]
    if not idx then return nil end
    local p = idx * 65536 + (variant or M.NO_SUMMONER)
    if female then p = p - 2147483648 end   -- 성별 비트(0x80000000) = 음수
    return p
end

--- persistentOutfitID -> 종류 (특좀이 아니면 nil). 표를 못 만들면 false
function M.kindOfPid(pid)
    local idx = M.outfitIndexOf(pid)
    if not idx then return nil end
    local t = indexKindTable()
    if not t then return false end
    return t[idx]
end

--- IsoZombie / IsoDeadBody -> 종류.
--- 좀비는 persistentOutfitID 의 아웃핏 번호로 본다. getOutfitName(HumanVisual.outfit)은
--- 재사용된 좀비 객체에서 이전 좀비의 이름이 남는다: HumanVisual.clear 가 outfit 을 지우지 않고,
--- 클라는 모델이 붙을 때에야 옷을 입혀서(ModelManager.dressInRandomOutfit) 그 전 틱들은
--- 이전 좀비의 아웃핏 이름이 보인다. 옷 ID 는 첫 패킷으로 바로 들어와 이 문제가 없다.
--- (10/30 실측: 호드매니저로 연달아 부른 배치가 직전 배치의 아웃핏 이름으로 읽혀 약 580마리가
---  엉뚱한 특좀으로 초기화됨. Zed_Test·Survivalist02_Late 일반 좀비도 특좀으로 읽힘)
--- 시체는 옷 ID getter 가 없어(IsoDeadBody) 죽을 때 modData 에 적어 둔 옷 ID(recordedPidOf)로 보고,
--- 없으면(이 기능 전에 죽은 시체) 아웃핏 이름으로 본다. 아웃핏 목록을 아직 못 읽었을 때도 이름으로 대신한다.
--- 좀비는 modData 를 보지 않는다: 시체를 끌 때 엔진이 만드는 ReanimatedPlayer 좀비도 시체 modData 를
--- 물려받는데, 그 좀비가 특좀으로 읽히면 내려놓을 때 루팅·보상이 다시 지급된다.
function M.kindOf(obj)
    if not obj then return nil end
    if instanceof(obj, "IsoZombie") then
        local kind = M.kindOfPid(obj:getPersistentOutfitID())
        if kind ~= false then return kind end
    elseif instanceof(obj, "IsoDeadBody") then
        local pid = M.recordedPidOf(obj)
        if pid then
            local kind = M.kindOfPid(pid)
            if kind then return kind end
        end
    end
    return M.kindOfOutfitName(obj:getOutfitName())
end

-- ── 시체의 원래 옷 ID 기록 ──────────────────────────────────────────────────
-- 시체를 끌면 엔진이 시체를 ReanimatedPlayer 좀비로 되살렸다가(IsoDeadBody.reanimateZombieForGrapple ->
-- reanimate 의 fakeDead 아님 경로 -> createPlayerZombieDescriptor) 내려놓을 때 다시 시체로 만든다.
-- 이때 옷 ID 가 ReanimatedPlayer 번호로 덮여 특좀 정보(아웃핏 번호·소환자 번호)가 사라진다.
-- (11/01 실측: 끌고 간 특좀 시체 9구를 강령술로 살리니 전부 pid=46858241 kind=nil)
-- modData 는 좀비 -> 시체(IsoDeadBody 생성자 copyTable), 시체 -> 되살린 좀비(reanimate copyTable)로
-- 따라가고 시체는 가상화되지 않아 청크 저장에 modData 가 같이 남는다. 그래서 특좀이 죽을 때 옷 ID 를 적는다.
-- 강령술(server.lua RiseUp)은 이 값으로 되살린 좀비의 옷 ID 를 되돌린다.
M.PID_KEY = "KnoxVariantPid"

-- 죽는 순간 실제로 입고 있던 의류 이름 (쉼표로 이음). 부활 때 시체에 남은 옷과 비교해 가져간 옷을 안다.
-- 아웃핏 목록과 바로 비교하지 않는 이유: 같은 자리를 쓰는 옷은 하나만 남고, 짝 보호대는 엔진이 따로 붙인다.
M.WORN_KEY = "KnoxVariantWorn"

--- 시체에 적힌 "죽을 때 입고 있던 옷" 집합. 없으면 nil
function M.recordedWornOf(obj)
    local s = obj and obj:getModData()[M.WORN_KEY]
    if type(s) ~= "string" then return nil end
    local out = {}
    for name in string.gmatch(s, "[^,]+") do out[name] = true end
    return out
end

--- 시체(또는 그 시체에서 나온 좀비)의 modData 에 적힌 원래 옷 ID. 없으면 nil
function M.recordedPidOf(obj)
    if not obj then return nil end
    local md = obj:getModData()
    local v = md and tonumber(md[M.PID_KEY])
    if not v or v == 0 then return nil end
    return v
end

local function modActive(id)
    local ok, list = pcall(getActivatedMods)
    if not ok or not list then return false end
    return list:contains(id) or list:contains("\\" .. id)
end

--- 종류의 기본 아웃핏이 쓰는 모드 아이템이 전부 있는가. 폴백이 없는 종류는 항상 true.
--- 스크립트는 기동 중에 바뀌지 않으므로 처음 판정한 값을 계속 쓴다.
M._depsOk = {}
function M.outfitDepsOk(kind)
    local fb = M.OUTFIT_FALLBACK[kind]
    if not fb then return true end
    local cached = M._depsOk[kind]
    if cached ~= nil then return cached end
    local sm = getScriptManager()
    if not sm then
        M.log("outfit deps: script manager not ready kind=" .. tostring(kind) .. ", using fallback this time")
        return false
    end
    local missing = {}
    for i = 1, #fb.items do
        if not sm:FindItem(fb.items[i]) then missing[#missing + 1] = fb.items[i] end
    end
    local mods = {}
    for i = 1, #fb.mods do
        mods[#mods + 1] = fb.mods[i] .. "=" .. tostring(modActive(fb.mods[i]))
    end
    local ok = #missing == 0
    M._depsOk[kind] = ok
    M.log("outfit deps kind=" .. tostring(kind) .. " ok=" .. tostring(ok)
        .. " outfit=" .. M.OUTFIT_PREFIX .. (ok and M.KIND_SLOT[kind] or fb.slot)
        .. " items=" .. (#fb.items - #missing) .. "/" .. #fb.items
        .. " mods[" .. table.concat(mods, ", ") .. "]"
        .. (ok and "" or (" missing[" .. table.concat(missing, ", ") .. "]")))
    return ok
end

--- 종류 -> 소환할 아웃핏 이름. 모드 아이템이 없으면 폴백 아웃핏.
function M.outfitOf(kind)
    local slot = M.KIND_SLOT[kind]
    if not slot then return nil end
    local fb = M.OUTFIT_FALLBACK[kind]
    if fb and not M.outfitDepsOk(kind) then slot = fb.slot end
    return M.OUTFIT_PREFIX .. slot
end

-- ── 아웃핏 고정 부착 무기 ─────────────────────────────────────────────────────
-- 좀비는 옷 ID 로 입을 때마다(소환·소환자 번호 재착용·가상화 복귀·클라 렌더) PersistentOutfits.applyOutfit 이
-- AttachedWeaponDefinitions.addRandomAttachedWeapon 을 부른다. attachedWeaponCustomOutfit[아웃핏 이름] 이 있으면
-- 그 목록에서 고르고, 고르는 난수(OutfitRNG)는 옷 ID 로 시드돼 서버·클라가 같은 결과를 낸다.
-- 부착 아이템은 죽을 때 IsoZombie.DoZombieInventory 가 인벤토리에 넣어 시체에서 루팅된다.
-- 형식은 바닐라 AttachedWeaponDefinitions.nightstick 과 같다 (Nightstick Left + 허리띠 Belt2 보장).
-- 바닐라 파일이 attachedWeaponCustomOutfit = {} 로 표를 새로 만들므로 바닐라 다음에 넣어야 한다.
require "Definitions/AttachedWeaponDefinitions"

M.ATTACHED_WEAPONS = {
    brute = {
        id = "knoxBruteNightstick",
        chance = 100,
        weaponLocation = { "Nightstick Left" },
        bloodLocations = nil,
        addHoles = false,
        daySurvived = 0,
        ensureItem = "Base.Belt2",
        weapons = { "Base.Nightstick" },
    },
}

local function registerAttachedWeapons()
    local awd = AttachedWeaponDefinitions
    if type(awd) ~= "table" or type(awd.attachedWeaponCustomOutfit) ~= "table" then
        M.log("WARNING AttachedWeaponDefinitions.attachedWeaponCustomOutfit missing, attached weapons not registered")
        return
    end
    for kind, def in pairs(M.ATTACHED_WEAPONS) do
        for slot, k in pairs(M.SLOT_KIND) do
            -- 부활 아웃핏에는 붙이지 않는다: 원래 진압봉은 시체에서 루팅됐거나 일어날 때 바닥에 떨어졌다.
            if k == kind and not M.RISEN_SLOT[slot] then
                local outfit = M.OUTFIT_PREFIX .. slot
                awd.attachedWeaponCustomOutfit[outfit] = { chance = 100, maxitem = 1, weapons = { def } }
                M.log("attached weapon registered outfit=" .. outfit .. " kind=" .. kind
                    .. " item=" .. tostring(def.weapons[1]) .. " location=" .. tostring(def.weaponLocation[1])
                    .. " ensure=" .. tostring(def.ensureItem))
            end
        end
    end
end
registerAttachedWeapons()

-- ── 고정 외형 (머리·수염) ─────────────────────────────────────────────────────
-- 머리·수염은 옷 ID 변형 번호로 시드된 OutfitRNG 가 HairOutfitDefinitions 를 보고 고른다
-- (PersistentOutfits.dressInOutfit -> Outfit.RandomData -> HairOutfitDefinitions
--  .getRandomMaleHaircut / getRandomBeard). 변형 번호가 소환자 번호라 같은 소환자(또는 소환자 없음)의
-- 특좀은 머리·수염이 똑같이 나오므로, 종류별로 외형을 아예 고정한다.
-- "Bald" = 바닐라 hairStyles.xml 스타일(남녀 모두, 바닐라 femaleHaircut 에도 쓰임), 수염 "null" = 빈 이름 = BeardStyles 0번(수염 없음).
-- 키는 바닐라 정의와 같다: femaleHaircut / maleHaircut / beard / haircutColor("r,g,b:확률") (없는 키는 Java initStringChance 가 null 로 둔다).
-- 클라도 옷 ID 로 직접 입히므로 서버·클라가 같은 정의를 가져야 한다 -> shared 에서 등록.
-- 정의 표는 Lua 파일을 읽을 때마다 다시 읽힌다(LuaManager: HairOutfitDefinitions.dirty = true).
M.FIXED_HAIR = {
    slammer  = { maleHaircut = "Bald:100", beard = "null:100" },
    banshee = { femaleHaircut = "Bald:100" },
    roach    = { maleHaircut = "CrewCut:100", beard = "null:100" },   -- 안전모(ChanceToFall 없음)에 거의 가려진다
    brute    = { maleHaircut = "Bald:100", femaleHaircut = "Bald:100" },   -- 성별 50%라 남녀 모두 대머리. 수염은 그대로
    tracer   = { maleHaircut = "Bald:100", beard = "null:100" },   -- 탈옥수: 빡빡이, 수염 없음(해골 얼굴 문신이 가려지지 않게)
    rumbler  = { maleHaircut = "Bald:100", beard = "null:100" },   -- 머리까지 전용 메시라 머리카락·수염이 뚫고 나오지 않게
    cultist  = { maleHaircut = "Bald:100", femaleHaircut = "Bald:100", beard = "null:100" },   -- 후드에 가려진다. 안 정하면 옷 조합마다 머리가 다르게 뽑혀 부활할 때 바뀐다
    scorpia  = { femaleHaircut = "KnoxCut:100", haircutColor = "0.11,0.09,0.09:100" },   -- 전용 머리(hairStyles.xml), 검정
}
-- 슬롯별 예외 (종류 정의보다 먼저 본다).
-- R03_00000 = 맨몸 로치: 럼블러가 터질 때 나오는 로치(KnoxRumbler.ROACH_OUTFIT)가 이 슬롯이다. 안전모가 없어 대머리로 고정.
M.FIXED_HAIR_SLOT = {
    ["R03_00000"] = { maleHaircut = "Bald:100", femaleHaircut = "Bald:100", beard = "null:100" },
}

local function registerFixedHair()
    local defs = HairOutfitDefinitions and HairOutfitDefinitions.haircutOutfitDefinition
    if type(defs) ~= "table" then
        M.log("WARNING HairOutfitDefinitions.haircutOutfitDefinition missing, fixed hair not registered")
        return
    end
    local risen = 0
    -- 종류의 모든 슬롯에 등록한다(브루트는 기본 02 + 폴백 07). outfitOf 는 모드 판정 결과를 캐시하므로
    -- 아이템 스크립트가 다 읽히기 전인 여기서는 부르지 않는다.
    for kind, kindDef in pairs(M.FIXED_HAIR) do
        for slot, k in pairs(M.SLOT_KIND) do
            if k == kind then
                local def = M.FIXED_HAIR_SLOT[slot] or kindDef
                local outfit = M.OUTFIT_PREFIX .. slot
                local found = false
                for i = 1, #defs do
                    if defs[i] and defs[i].outfit == outfit then found = true end
                end
                if not found then
                    table.insert(defs, { outfit = outfit, femaleHaircut = def.femaleHaircut,
                        maleHaircut = def.maleHaircut, beard = def.beard, haircutColor = def.haircutColor })
                    if M.RISEN_SLOT[slot] then
                        risen = risen + 1   -- 수백 개라 한 줄로 묶어 적는다
                    else M.log("fixed hair registered outfit=" .. outfit .. " kind=" .. kind
                        .. " femaleHaircut=" .. tostring(def.femaleHaircut)
                        .. " maleHaircut=" .. tostring(def.maleHaircut)
                        .. " beard=" .. tostring(def.beard)
                        .. " color=" .. tostring(def.haircutColor)) end
                end
            end
        end
    end
    M.log("fixed hair registered for risen outfits n=" .. risen)
end
registerFixedHair()

-- 종류별 고정 피부 텍스처 (media/textures/Body/<이름>.png). 무작위 좀비 피부(M_ZedBody0N_levelL,
-- 옷 ID 변형 번호 시드) 대신 HumanVisual:setSkinTextureName 으로 덮어쓴다 (getSkinTexture 가 이 이름을 먼저 쓴다).
-- 옷 ID 로 다시 입히면 HumanVisual.clear 가 이름을 지우므로, 클라(variantspawn 렌더용)와 서버(시체·저장용)가
-- 각자 다시 넣는다. 이름은 HumanVisual 직렬화·copyFrom 으로 시체에 따라간다.
M.FIXED_SKIN = {
    slammer  = "Knox_SlammerGrey_M",
    banshee = "Knox_BansheeBurn_F",   -- 전신 화상 붕대 + 양눈 가림 + 입술 없는 이빨 (여성 UV, 바닐라 F_ZedBody 알파 유지)
    roach    = "Knox_RoachBlood_M",     -- 피투성이: 손·전완(반팔 밖) 끌린 피, 목 흘러내린 피, 몸통은 허리 쪽으로 흠뻑 (M_ZedBody02_level2 기반, 알파 유지)
    tracer   = "Knox_TracerInk_M",      -- 탈옥수 전신 문신(치카노 블랙앤그레이, 바닐라 흰 눈을 살린 해골 얼굴). 1024px, M_ZedBody01_level1 기반, 알파 유지
    scorpia  = "Knox_SpikeSkin_F",      -- 해부도 근육(오른쪽 상체·골반·왼다리). 1024px. 턱·오른팔뚝·오른손은 알파 0 으로 뚫고 전용 메시가 대신한다
}

-- 몸 일부가 없는 종류: 바닐라가 무작위로 넣는 붕대·상처(IsoZombie.addRandomVisualBandages / addRandomVisualDamages,
-- 몸 장식 bodyVisuals)가 없는 부위에 걸리면 허공에 뜬다. 옷 마스크로는 안 가려진다.
--   낱말 목록 = 이름에 그 낱말이 든 붕대만 뺀다, "all" = 붕대와 상처를 전부 뺀다
M.STRIP_VISUALS = {
    roach   = { "Groin", "UpperLeg", "LowerLeg", "Foot" },   -- 하반신이 없다. 상체 붕대는 둔다
    scorpia = "all",   -- 턱·오른팔뚝·오른손이 없고, 상처 모형은 겉뼈·드러난 근육과 겹친다
}

--- 없는 부위에 걸리는 몸 장식을 뺀다. 반환: 뺀 개수 (대상 종류가 아니면 0)
function M.stripBodyVisuals(zombie, kind)
    local words = kind and M.STRIP_VISUALS[kind]
    if not zombie or not words then return 0 end
    local hv = zombie:getHumanVisual()
    local list = hv and hv:getBodyVisuals()
    if not list then return 0 end
    if words == "all" then
        local n = list:size()
        list:clear()
        return n
    end
    local removed = 0
    for i = list:size() - 1, 0, -1 do
        local iv = list:get(i)
        local name = iv and (tostring(iv:getItemType()) .. " " .. tostring(iv:getClothingItemName())) or ""
        if string.find(name, "Bandage_", 1, true) then
            for _, w in ipairs(words) do
                if string.find(name, w, 1, true) then
                    -- 객체로 지운다. 숫자를 넘기면 Kahlua 가 Double 로 보내 remove(Object) 가 잡혀 아무것도 안 지워진다
                    if list:remove(iv) then removed = removed + 1 end
                    break
                end
            end
        end
    end
    return removed
end

--- 고정 피부가 있는 종류면 넣는다. 반환: 바뀌었으면 true
function M.applyFixedSkin(zombie, kind)
    local name = M.FIXED_SKIN[kind]
    if not name or not zombie then return false end
    local hv = zombie:getHumanVisual()
    if not hv then return false end
    if hv:getSkinTexture() == name then return false end
    hv:setSkinTextureName(name)
    return true
end

function M.femaleChance(kind)
    return M.FEMALE_CHANCE[kind] or 50
end

-- ── 변형 번호(소환자 번호) 산술 ──────────────────────────────────────────────
local function lowBits(pid)
    return pid - math.floor(pid / 65536) * 65536          -- 0~65535 (음수 pid 포함)
end

function M.variantOf(pid)
    if type(pid) ~= "number" then return nil end
    local low = lowBits(pid)
    if low >= 32768 then low = low - 32768 end            -- 모자 탈락 비트 제거
    return low
end

function M.withVariant(pid, variant)
    local low = lowBits(pid)
    local hat = (low >= 32768) and 32768 or 0
    return pid - low + hat + variant
end

-- ── 소환자 표 ────────────────────────────────────────────────────────────────
M._summoners = nil   -- MP 클라가 서버에서 받은 사본

local function summonerTable()
    if isClient() then return M._summoners end
    return ModData.getOrCreate(M.SUMMONER_KEY)
end

--- 좀비의 소환자 이름 (없으면 nil)
function M.summonerOf(zombie)
    if not zombie then return nil end
    local v = M.variantOf(zombie:getPersistentOutfitID())
    if not v or v == M.NO_SUMMONER then return nil end
    local t = summonerTable()
    if not t then return nil end
    local name = t[tostring(v)]
    if type(name) ~= "string" or name == "" then return nil end
    return name
end

--- [서버/SP] 소환자 이름 -> 번호. 처음 보는 이름이면 다음 번호를 배정하고 표를 전송한다.
function M.summonerIndexFor(summoner)
    if type(summoner) ~= "string" or summoner == "" then return M.NO_SUMMONER end
    local t = ModData.getOrCreate(M.SUMMONER_KEY)
    for i = 2, M.MAX_SUMMONER do
        if t[tostring(i)] == summoner then return i end
    end
    local nxt = tonumber(t["_next"]) or 2
    if nxt < 2 or nxt > M.MAX_SUMMONER then nxt = 2 end
    local old = t[tostring(nxt)]
    t[tostring(nxt)] = summoner
    t["_next"] = (nxt >= M.MAX_SUMMONER) and 2 or (nxt + 1)
    if old then
        M.log("summoner slot " .. nxt .. " reused (was " .. tostring(old) .. ")")
    end
    M.log("summoner " .. tostring(summoner) .. " -> slot " .. nxt)
    if isServer() then ModData.transmit(M.SUMMONER_KEY) end
    return nxt
end

--- [서버/SP] 방금 소환한 특좀의 변형 번호를 소환자 번호로 바꿔 다시 입힌다.
--- addZombiesInOutfit 과 같은 Lua 호출 안에서 해야 첫 ZombiePacket 에 새 옷 ID 가 실린다
--- (클라는 처음 받은 outfitId 로만 옷을 입힌다, NetworkZombieSimulator.parseZombie).
function M.applySummoner(zed, summoner)
    local idx = M.summonerIndexFor(summoner)
    local pid = zed:getPersistentOutfitID()
    if not pid or pid == 0 then
        M.log("applySummoner: zombie has no outfit id, summoner not stored")
        return idx
    end
    local newPid = M.withVariant(pid, idx)
    if newPid ~= pid then
        zed:dressInPersistentOutfitID(newPid)
    end
    return idx
end

--- [서버/SP] 특좀 1마리 소환. 반환: IsoZombie 또는 nil
function M.spawn(x, y, z, kind, summoner)
    local outfit = M.outfitOf(kind)
    if not outfit then
        M.log("spawn: unknown kind " .. tostring(kind))
        return nil
    end
    local zeds = addZombiesInOutfit(x, y, z, 1, outfit, M.femaleChance(kind))
    if not zeds or zeds:size() == 0 then return nil end
    return zeds:get(0)
end

-- ── MP 클라: 소환자 표 수신 ──────────────────────────────────────────────────
if isClient() then
    Events.OnReceiveGlobalModData.Add(function(name, data)
        if name ~= M.SUMMONER_KEY then return end
        if type(data) == "table" then
            M._summoners = data
            local n = 0
            for k, _ in pairs(data) do
                if k ~= "_next" then n = n + 1 end
            end
            M.log("summoner table received entries=" .. n)
        end
    end)
    Events.OnGameStart.Add(function()
        ModData.request(M.SUMMONER_KEY)
    end)
end

-- ── [서버/SP] 기동 검사 ──────────────────────────────────────────────────────

local function outfitSet(female)
    local set, n = {}, 0
    local ok, list = pcall(getAllOutfits, female)
    if not ok or not list then return nil, 0 end
    for i = 0, list:size() - 1 do
        set[list:get(i)] = true
        n = n + 1
    end
    return set, n
end

--- 구역 정의(ZombiesZoneDefinition) 정리.
--- 구역 정의가 없는 아웃핏 이름을 가리키면 엔진이 전체 아웃핏 중 무작위로 고른다
--- (ZombiesZoneDefinition.applyDefinition / getRandomOutfit -> OutfitManager.GetRandomOutfit).
--- 그 후보에 KnoxVariant_* 도 들어 있어 월드 좀비가 특좀이 될 수 있다. 바닐라에도
--- 그런 항목이 있다(B42.21: 성별 지정 없는 남성 전용 GuitarGuy·Hunter·스트리퍼, 없는 이름
--- StripperWhite, 여성판이 없는 Clubgoer gender=female). 폴백이 일어나지 않게 고친다:
---   성별 미지정인데 한쪽 성별에만 있는 이름 -> 그 성별로 지정
---   지정 성별에 없거나 어느 쪽에도 없는 이름 -> 항목 제거
--- Java 는 이 Lua 표를 첫 사용 때 읽는다(ZombiesZoneDefinition.dirty 초기 true).
--- 서버·MP 클라 양쪽에서 똑같이 돌아야 한다 (파일 끝 OnInitGlobalModData 주석: 커스텀 아웃핏 번호).
function M.sanitizeZoneDefs()
    if M._zoneSanitized then return true end
    local zzd = ZombiesZoneDefinition
    if type(zzd) ~= "table" then
        M.log("zone defs: ZombiesZoneDefinition table missing, skipped")
        return false
    end
    local fem, nf = outfitSet(true)
    local mal, nm = outfitSet(false)
    if not fem or not mal or nf == 0 or nm == 0 then
        M.log("zone defs: outfit list not ready (female=" .. tostring(nf) .. " male=" .. tostring(nm) .. "), skipped")
        return false
    end
    local fixes, removes = {}, {}
    for zoneName, zone in pairs(zzd) do
        if type(zone) == "table" then
            for key, e in pairs(zone) do
                if type(e) == "table" and type(e.name) == "string" then
                    local g = type(e.gender) == "string" and string.lower(e.gender) or ""
                    local inF, inM = fem[e.name] == true, mal[e.name] == true
                    if g == "male" then
                        if not inM then removes[#removes + 1] = { zone, key, zoneName, e.name, "no male outfit" } end
                    elseif g == "female" then
                        if not inF then removes[#removes + 1] = { zone, key, zoneName, e.name, "no female outfit" } end
                    elseif not inF and not inM then
                        removes[#removes + 1] = { zone, key, zoneName, e.name, "no outfit" }
                    elseif not inF then
                        fixes[#fixes + 1] = { e, "male", zoneName }
                    elseif not inM then
                        fixes[#fixes + 1] = { e, "female", zoneName }
                    end
                end
            end
        end
    end
    for i = 1, #fixes do
        local f = fixes[i]
        f[1].gender = f[2]
        M.log("zone defs: " .. tostring(f[3]) .. "." .. tostring(f[1].name) .. " gender -> " .. f[2])
    end
    for i = 1, #removes do
        local r = removes[i]
        r[1][r[2]] = nil
        M.log("zone defs: removed " .. tostring(r[3]) .. "." .. tostring(r[4]) .. " (" .. r[5] .. ")")
    end
    M.log("zone defs sanitized: genderFixed=" .. #fixes .. " removed=" .. #removes
        .. " outfits female=" .. nf .. " male=" .. nm)
    M._zoneSanitized = true
    return true
end

--- 아웃핏 목록 지문. 월드를 만든 뒤 아웃핏 목록(모드 추가·삭제, 게임 업데이트)이 바뀌면
--- 번호가 밀려 저장된 좀비 일부가 다른 아웃핏(특좀 포함)으로 바뀐다. 감지만 하고 크게 기록한다.
local function hashNames(list, h)
    for i = 0, list:size() - 1 do
        local s = list:get(i)
        for j = 1, string.len(s) do
            h = h * 31 + string.byte(s, j)
            h = h - math.floor(h / 2147483647) * 2147483647
        end
        h = h * 31 + 124
        h = h - math.floor(h / 2147483647) * 2147483647
    end
    return h
end

function M.checkOutfitFingerprint()
    local okF, fl = pcall(getAllOutfits, true)
    local okM, ml = pcall(getAllOutfits, false)
    if not okF or not okM or not fl or not ml or fl:size() == 0 or ml:size() == 0 then
        M.log("outfit fingerprint: outfit list not ready, skipped")
        return
    end
    local h = hashNames(ml, hashNames(fl, 7))
    local fp = tostring(fl:size()) .. "/" .. tostring(ml:size()) .. "/" .. tostring(h)
    local t = ModData.getOrCreate("KnoxOutfitPrint")
    local prev = t["fp"]
    if prev == nil then
        t["fp"] = fp
        M.log("outfit fingerprint stored " .. fp)
    elseif prev ~= fp then
        M.log("WARNING outfit list changed since this world was created (was " .. tostring(prev)
            .. " now " .. fp .. "). Outfit indices shifted: saved zombies may wear other outfits and"
            .. " ordinary zombies may have become Knox variants. Keep the mod list and game version"
            .. " fixed for the season, or reset the world.")
    else
        M.log("outfit fingerprint ok " .. fp)
    end
end

--- 이전 추적 방식이 남긴 글로벌 ModData 정리 (1회성, 남아 있을 때만)
function M.removeLegacyKeys()
    local keys = { "KVVariants", "KnoxVariantLost", "KnoxVariantLive" }
    for i = 1, #keys do
        if ModData.exists(keys[i]) then
            ModData.remove(keys[i])
            M.log("removed legacy global moddata " .. keys[i])
        end
    end
end

-- getAllOutfits 는 ModelManager.create() 를 부른다(이미 만들어졌으면 no-op, 전용 서버는 그래픽 생략).
-- OnGameBoot(SP 메인 메뉴)에서는 부르지 않고 월드 초기화 때 한 번에 한다.
-- 서버/SP: 고정 피부 특좀이 죽을 때 시체에도 피부가 따라가게 한다.
-- IsoZombie.onKilled: DoZombieInventory(옷을 다시 입히면 피부 이름이 지워질 수 있음) -> OnZombieDead -> DoDeath(시체가 HumanVisual 복사).
-- 슬래머는 KnoxSlammerServer 스캔도 넣지만, 같은 이름이면 applyFixedSkin 이 아무것도 안 한다.
if not isClient() then
    Events.OnZombieDead.Add(function(z)
        if not z then return end
        -- 원래 옷 ID 기록: 옷 ID 가 특좀일 때만 적는다. 끌던 ReanimatedPlayer 좀비처럼 옷 ID 가 덮인 좀비는
        -- 시체에서 물려받은 기존 값을 그대로 둔다(덮어쓰지 않음).
        local pid = z:getPersistentOutfitID()
        if M.kindOfPid(pid) then
            local md = z:getModData()
            md[M.WORN_KEY] = table.concat(M.wornNames(z:getWornItems()), ",")
            if md[M.PID_KEY] ~= pid then
                md[M.PID_KEY] = pid
                M.log("pid recorded on death kind=" .. tostring(M.kindOfPid(pid)) .. " pid=" .. tostring(pid)
                    .. " zid=" .. tostring(z:getOnlineID()))
            end
        elseif M.recordedPidOf(z) then
            M.log("pid kept on death (outfit id replaced) pid=" .. tostring(pid)
                .. " recorded=" .. tostring(M.recordedPidOf(z)) .. " zid=" .. tostring(z:getOnlineID()))
        end
        local kind = M.kindOf(z)
        local nb = M.stripBodyVisuals(z, kind)
        if nb > 0 then M.log("body visuals removed on death kind=" .. tostring(kind) .. " n=" .. tostring(nb)) end
        if not kind or not M.FIXED_SKIN[kind] then return end
        if M.applyFixedSkin(z, kind) then
            M.log("fixed skin set on death kind=" .. kind .. " skin=" .. tostring(z:getHumanVisual():getSkinTexture()))
        end
    end)
end

-- MP 클라도 같은 구역 정의 정리를 해야 한다. 구역 정의의 항목마다 엔진이 "ZZD.<구역>.<아웃핏>" 커스텀 아웃핏을
-- PersistentOutfits 에 등록하고(ZombiesZoneDefinition.registerCustomOutfits), 그 뒤에 "ReanimatedPlayer" 가 붙는다.
-- 번호는 등록 순서라 서버만 항목을 지우면 서버 쪽 번호가 지운 만큼 당겨져 클라와 어긋난다.
-- (11/01 실측: 서버 ReanimatedPlayer = 715. 시체를 끌면 엔진이 시체를 ReanimatedPlayer 로 되살리는데
--  클라는 715 를 다른 ZZD 아웃핏으로 읽어 군복·털모자 차림으로 바뀌어 보였다. 구역 출현 좀비도 같은 이유로 엉뚱한 옷.)
-- 순서: GlobalModData.init(OnInitGlobalModData) -> PersistentOutfits.init 이 서버·클라 양쪽에서 같다(IsoWorld.init).
if isClient() then
    Events.OnInitGlobalModData.Add(function()
        M.sanitizeZoneDefs()
    end)
end

if not isClient() then
    Events.OnInitGlobalModData.Add(function()
        M.sanitizeZoneDefs()
        M.removeLegacyKeys()
        M.checkOutfitFingerprint()
        ModData.getOrCreate(M.SUMMONER_KEY)
    end)
end
