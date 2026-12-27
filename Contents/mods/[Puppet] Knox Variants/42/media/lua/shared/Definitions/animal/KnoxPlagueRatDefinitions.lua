-- 역병생쥐 knoxplaguerat 등록 (B42). 규칙은 shared/KnoxPlagueRat.lua 머리 주석.
--
-- 바닐라 rat 정의를 복사해 아래만 바꾼다 (KE 감염된 쥐와 같은 항목):
--   * 야생 아님, 사람·좀비를 보고 도망가지 않음, 번식·성장·노화 없음, 줍기·쓰다듬기 불가
--   * 피해 1.2, 받는 피해 배율 0.2, 맨손 밟기로 한 번에 죽지 않음
--   * 텍스처 media/textures/Body/KnoxCultistRat.png (엔진이 동물 피부는 Body 폴더에서만 찾는다. 쥐 장판이 쓰는 textures/KnoxCultistRat.png 와 같은 그림). 모델·애니는 바닐라 쥐 그대로
--   * 도축 결과는 바닐라 회색 쥐(ratgrey)와 같다
-- 등록은 OnGameBoot (바닐라 RatDefinitions.lua 가 읽힌 뒤, 엔진이 AnimalDefinitions 를 읽기 전).
require "KnoxPlagueRat"
local P = KnoxPlagueRat
local LOG = "[KnoxVariants][PlagueRat] "

local function deepCopy(o)
    if type(o) ~= "table" then return o end
    local c = {}
    for k, v in pairs(o) do c[k] = deepCopy(v) end
    return c
end

local function register()
    local src = AnimalDefinitions and AnimalDefinitions.animals and AnimalDefinitions.animals["rat"]
    local breed = src and src.breeds and deepCopy(src.breeds["grey"])
    if not breed then
        print(LOG .. "ERROR vanilla rat definition missing, plague rat not registered")
        return
    end
    local def = deepCopy(src)
    def.group = P.TYPE
    def.wild = false
    def.alwaysFleeHumans = false
    def.fleeZombies = false
    def.sitRandomly = false
    def.canBePet = false
    def.canBePicked = false
    def.canBeKilledWithoutWeapon = false
    def.attackIfStressed = false
    def.attackBack = false
    def.knockdownAttack = false
    def.baseDmg = 1.2
    def.healthLossMultiplier = 0.2
    def.stages = { [P.TYPE] = { ageToGrow = 999999999 } }
    def.mate = nil
    def.babyType = nil
    def.pregnantPeriod = nil
    def.timeBeforeNextPregnancy = nil
    def.minAgeForBaby = nil
    def.minAge = nil
    def.maxAgeGeriatric = nil
    breed.name = P.BREED
    breed.texture = "KnoxCultistRat"
    breed.textureMale = "KnoxCultistRat"
    def.breeds = { [P.BREED] = breed }
    AnimalDefinitions.animals[P.TYPE] = def

    -- 도축 부위·뼈·경험치. 표가 없으면 바닐라 setAnimalBodyData 가 오류를 낸다
    local parts = deepCopy(AnimalPartsDefinitions.animals["ratgrey"])
    AnimalPartsDefinitions.animals[P.TYPE .. P.BREED] = parts
    -- 동물 정보창 표도 종류 이름으로 바로 찾는다
    local avatar = AnimalAvatarDefinition and AnimalAvatarDefinition["rat"]
    if avatar then
        local a = deepCopy(avatar)
        a.hook = false
        AnimalAvatarDefinition[P.TYPE] = a
    end
    print(LOG .. "registered type=" .. P.TYPE .. " avatar=" .. tostring(avatar ~= nil) .. " butcherParts=" .. #parts.parts)
end

Events.OnGameBoot.Add(register)
