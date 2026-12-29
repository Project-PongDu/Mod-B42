-- KnoxSpawnMenu: 우클릭 메뉴로 특수좀비를 종류별로 소환한다 (B42).
--   땅 우클릭 -> "[Knox Variants] 특수좀비 소환" -> 종류. 누른 칸에 1마리.
--   맨 아래 항목은 누른 칸 둘레 10칸의 역병생쥐 시체를 치운다 (너바나 한 번에 실제 시체가 290구 생긴다).
-- 바닐라 디버그 메뉴와 같은 조건으로만 보인다: SP = 디버그 모드, MP = 디버그 메뉴 권한이 있는 역할.
-- SP 는 여기서 바로 소환하고, MP 는 서버(server/KnoxSpawnMenuServer.lua)에 요청한다.
require "KnoxVariantId"
require "KnoxPlagueRat"

local LOG = "[KnoxVariants][SpawnMenu] "

-- 메뉴 순서. 이름은 이름표와 같은 번역(IGUI_KnoxVariants_name_<종류>)을 쓴다.
-- 종류를 새로 만들면 여기에도 넣는다 (빠지면 게임 시작 때 로그로 알린다)
local ORDER = { "banshee", "brute", "roach", "tracer", "slammer", "rumbler", "cultist", "scorpia", "sprinter" }

local function allowed(playerObj)
    if not isClient() then return isDebugEnabled() end
    local role = playerObj:getRole()
    return role ~= nil and role:hasCapability(Capability.UseDebugContextMenu)
end

local function clickedSquare(worldobjects)
    for _, o in ipairs(worldobjects) do
        local sq = o:getSquare()
        if sq then return sq end
    end
    return nil
end

local function onSpawn(playerObj, kind, x, y, z)
    print(LOG .. "request kind=" .. tostring(kind) .. " at " .. tostring(x) .. "," .. tostring(y) .. "," .. tostring(z))
    if isClient() then
        sendClientCommand(playerObj, "KnoxSpawnMenu", "Spawn", { kind = kind, x = x, y = y, z = z })
        return
    end
    local zed = KnoxVariantId.spawn(x, y, z, kind, nil)
    print(LOG .. "spawned kind=" .. tostring(kind) .. " ok=" .. tostring(zed ~= nil)
        .. " outfit=" .. tostring(KnoxVariantId.outfitOf(kind)))
end

local function onSweep(playerObj, x, y, z)
    print(LOG .. "sweep plague rat corpses at " .. tostring(x) .. "," .. tostring(y) .. "," .. tostring(z))
    if isClient() then
        sendClientCommand(playerObj, KnoxPlagueRat.NET, "Sweep", { x = x, y = y, z = z })
    elseif KnoxPlagueRatServer then
        KnoxPlagueRatServer.sweep(x, y, z)
    end
end

local function onFillMenu(player, context, worldobjects, test)
    local playerObj = getSpecificPlayer(player)
    if not playerObj or not allowed(playerObj) then return end
    local sq = clickedSquare(worldobjects)
    if not sq then return end
    if test and ISWorldObjectContextMenu.Test then return true end
    local opt = context:addOption(getText("IGUI_KnoxVariants_SpawnMenu"), worldobjects, nil)
    local sub = ISContextMenu:getNew(context)
    context:addSubMenu(opt, sub)
    for i = 1, #ORDER do
        local kind = ORDER[i]
        sub:addOption(getText("IGUI_KnoxVariants_name_" .. kind), playerObj, onSpawn, kind, sq:getX(), sq:getY(), sq:getZ())
    end
    sub:addOption(getText("IGUI_KnoxVariants_SweepPlagueRats"), playerObj, onSweep, sq:getX(), sq:getY(), sq:getZ())
end
Events.OnFillWorldObjectContextMenu.Add(onFillMenu)

Events.OnGameStart.Add(function()
    local listed = {}
    for i = 1, #ORDER do listed[ORDER[i]] = true end
    for kind, _ in pairs(KnoxVariantId.KIND_SLOT) do
        if not listed[kind] then print(LOG .. "WARNING kind missing from menu: " .. tostring(kind)) end
    end
end)
