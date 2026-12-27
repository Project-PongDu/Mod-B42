-- 역병생쥐 시체 이름을 "역병생쥐" 로 정한다 (12-27 사용자).
-- 바닐라 이름은 "품종 종류" 라서 품종을 비우면 앞에 빈칸이 남는다. 엔진은 아래 함수를 부른 뒤에 죽은 동물의 이름을 시체로 옮긴다
-- (IsoDeadBody.setAnimalData). 살아있을 때 이름을 붙이면 머리 위에 이름표가 뜨므로 시체가 되는 순간에만 붙인다.
require "KnoxPlagueRat"
require "Definitions/animal/ButcheringUtil"
local P = KnoxPlagueRat

-- 엔진이 동물을 시체로 바꿀 때 이름으로 부르는 전역 함수
local setBodyData = setAnimalBodyData
function setAnimalBodyData(died, modData)
    setBodyData(died, modData)
    if modData["AnimalType"] ~= P.TYPE then return end
    died:setCustomName(getText("IGUI_AnimalType_" .. P.TYPE))
end
