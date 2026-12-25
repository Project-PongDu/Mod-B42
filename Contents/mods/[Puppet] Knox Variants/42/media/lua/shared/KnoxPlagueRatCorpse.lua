-- 역병생쥐 시체는 도축할 수 없다: 고기·가죽·머리·뼈가 안 나온다 (12-26 사용자). 줍기·버리기는 그대로 된다.
-- 메뉴는 client/KnoxVariants/plague_rat_corpse.lua 가 숨기고, 여기는 액션과 서버 지급을 막는다.
require "KnoxPlagueRat"
require "Definitions/animal/ButcheringUtil"
require "TimedActions/Animals/ISButcherAnimal"
require "TimedActions/Animals/ISGetAnimalBones"
require "TimedActions/Animals/ISPutAnimalOnHook"
local P = KnoxPlagueRat

--- 바닥의 시체(IsoDeadBody)와 주운 시체 아이템 둘 다 받는다 (엔진이 modData 를 복사한다)
function P.isCorpse(body)
    if not body then return false end
    local md = body:getModData()
    return md ~= nil and md["AnimalType"] == P.TYPE
end

-- 엔진이 동물을 시체로 바꿀 때 이름으로 부르는 전역 함수
local setBodyData = setAnimalBodyData
function setAnimalBodyData(died, modData)
    setBodyData(died, modData)
    if modData["AnimalType"] ~= P.TYPE then return end
    modData["parts"] = false
    modData["leather"] = false
    modData["babyLeather"] = nil
    modData["head"] = false
    modData["BloodQty"] = 0
end

local fromGround = ButcheringUtil.butcherAnimalFromGround
function ButcheringUtil.butcherAnimalFromGround(carcass, player, keepCorpse)
    if P.isCorpse(carcass) then
        print("[KnoxVariants][PlagueRat] butcher refused: plague rat corpse")
        return nil
    end
    return fromGround(carcass, player, keepCorpse)
end

local function block(class)
    local isValid = class.isValid
    function class:isValid()
        return not P.isCorpse(self.body) and isValid(self)
    end
end
block(ISButcherAnimal)
block(ISGetAnimalBones)
block(ISPutAnimalOnHook)
