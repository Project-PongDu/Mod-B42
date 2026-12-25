-- 컬티스트 전용 쥐 knoxcultistrat 등록 (B42). 규칙은 shared/KnoxCultist.lua 머리 주석.
--
-- 바닐라 rat 정의를 복사해 아래만 바꾼다:
--   * wild = false, alwaysFleeHumans = false : 사람을 보고 도망가지 않는다
--   * fleeZombies = false                     : 좀비(컬티스트 포함)를 보고 도망가지 않는다
--     (엔진 기본값 true. 야생이 아닌 동물이 좀비를 피하는지는 이 값이 정한다: BaseAnimalBehavior)
--   * 번식·성장 없음, 줍기·쓰다듬기 불가 (배고픔·목마름 값은 바닐라 그대로 둔다). 무기 없이 밟아 죽이는 건 바닐라 쥐처럼 된다
--   * 애니셋 knoxcultistrat = 바닐라 rat 애니셋 복사 + 빠른 달리기 노드(조건 KnoxRatDash)
--   * 텍스처 KnoxCultistRat (media/textures/KnoxCultistRat.png, 검붉은 피투성이)
-- 등록은 OnGameBoot (바닐라 RatDefinitions.lua 가 읽힌 뒤, 엔진이 AnimalDefinitions 를 읽기 전).
require "KnoxCultist"
local C = KnoxCultist

local function deepCopy(o)
    if type(o) ~= "table" then return o end
    local c = {}
    for k, v in pairs(o) do c[k] = deepCopy(v) end
    return c
end

local function register()
    local key = C.RAT_TYPE
    local src = AnimalDefinitions and AnimalDefinitions.animals and AnimalDefinitions.animals["rat"]
    if not src then
        print("[KnoxVariants][Cultist] ERROR rat definition missing, cultist rat not registered")
        return
    end
    local def = deepCopy(src)
    def.animset = key
    def.group = key
    def.wild = false
    def.alwaysFleeHumans = false
    def.fleeZombies = false
    def.sitRandomly = false
    def.canBePet = false
    def.canBePicked = false
    def.attackIfStressed = false
    def.stages = { [key] = { ageToGrow = 999999999 } }
    def.mate = nil
    def.babyType = nil
    def.pregnantPeriod = nil
    def.timeBeforeNextPregnancy = nil
    def.minAgeForBaby = nil
    def.minAge = nil
    def.maxAgeGeriatric = nil
    local breed = deepCopy(src.breeds and src.breeds[C.RAT_BREED])
    if not breed then
        print("[KnoxVariants][Cultist] ERROR rat breed missing: " .. tostring(C.RAT_BREED))
        return
    end
    breed.texture = "KnoxCultistRat"
    breed.textureMale = "KnoxCultistRat"
    def.breeds = { [C.RAT_BREED] = breed }
    AnimalDefinitions.animals[key] = def

    -- 도축 부위 표와 동물 정보창 표는 종류 이름으로 바로 찾는다 (없으면 UI 가 오류를 낸다)
    local parts = AnimalPartsDefinitions and AnimalPartsDefinitions.animals and AnimalPartsDefinitions.animals["rat" .. C.RAT_BREED]
    if parts then AnimalPartsDefinitions.animals[key .. C.RAT_BREED] = deepCopy(parts) end
    local avatar = AnimalAvatarDefinition and AnimalAvatarDefinition["rat"]
    if avatar then
        local a = deepCopy(avatar)
        a.hook = false
        AnimalAvatarDefinition[key] = a
    end
    print("[KnoxVariants][Cultist] rat type registered key=" .. key .. " parts=" .. tostring(parts ~= nil)
        .. " avatar=" .. tostring(avatar ~= nil))
end

Events.OnGameBoot.Add(register)
