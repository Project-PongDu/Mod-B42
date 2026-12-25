-- 역병생쥐 시체 우클릭 메뉴: 줍기만 남긴다. 도축을 막는 쪽은 shared/KnoxPlagueRatCorpse.lua.
if isServer() then return end

require "KnoxPlagueRatCorpse"
require "ISUI/Animal/ISAnimalContextMenu"
local P = KnoxPlagueRat

local function pickUpText(body)
    return getText(body:isAnimalSkeleton() and "ContextMenu_PickUpSkeleton" or "ContextMenu_PickUpAnimalBody")
end

local fromInv = AnimalContextMenu.doAnimalBodyMenuFromInv
AnimalContextMenu.doAnimalBodyMenuFromInv = function(context, playerObj, body)
    if not P.isCorpse(body) then return fromInv(context, playerObj, body) end
    if playerObj:getInventory():contains(body) then return end
    context:addOption(pickUpText(body), playerObj, ISInventoryPaneContextMenu.grabCorpseItem, body)
end

local onGround = AnimalContextMenu.doAnimalBodyMenu
AnimalContextMenu.doAnimalBodyMenu = function(context, player, body)
    if not P.isCorpse(body) then return onGround(context, player, body) end
    local option = context:addOption(body:getCustomName())
    option.iconTexture = getTexture(body:getInvIcon())
    local sub = ISContextMenu:getNew(context)
    context:addSubMenu(option, sub)
    local grab = sub:addOption(pickUpText(body), nil, ISWorldObjectContextMenu.onGrabCorpseItem, body, player)
    ISWorldObjectContextMenu.initWorldItemHighlightOption(grab, body)
end
