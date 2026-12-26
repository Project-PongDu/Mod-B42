-- holy_water.lua : 이교도의 성수 우클릭 "마시기" (동작·효과는 shared/KnoxHolyWater.lua)

require "KnoxHolyWater"

local FULL_TYPE = "KnoxVariants.KnoxHereticHolyWater"

local function drink(playerObj, item)
    ISInventoryPaneContextMenu.transferIfNeeded(playerObj, item)
    ISTimedActionQueue.add(KnoxHolyWaterAction:new(playerObj, item))
end

Events.OnFillInventoryObjectContextMenu.Add(function(player, context, items)
    local playerObj = getSpecificPlayer(player)
    if not playerObj then return end
    for i = 1, #items do
        local entry = items[i]
        local item = instanceof(entry, "InventoryItem") and entry or entry.items[1]
        if item and item:getFullType() == FULL_TYPE then
            context:addOptionOnTop(getText("ContextMenu_Drink"), playerObj, drink, item)
            return
        end
    end
end)
