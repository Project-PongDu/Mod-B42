-- KnoxSpawnMenuServer: 우클릭 소환 메뉴(client/KnoxSpawnMenu.lua)의 MP 서버 쪽. SP 는 클라가 바로 소환하므로 쓰지 않는다.
if not isServer() then return end

require "KnoxVariantId"

local LOG = "[KnoxVariants][SpawnMenuServer] "
local MAX_DIST = 80   -- 요청한 플레이어에게서 이보다 먼 자리는 거절한다 (칸)

local function reject(player, why)
    print(LOG .. "rejected from=" .. tostring(player and player:getUsername()) .. " why=" .. tostring(why))
end

Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= "KnoxSpawnMenu" or command ~= "Spawn" then return end
    local role = player and player:getRole()
    if not role or not role:hasCapability(Capability.UseDebugContextMenu) then return reject(player, "no permission") end
    local kind = args and args["kind"]
    if type(kind) ~= "string" or not KnoxVariantId.KIND_SLOT[kind] then return reject(player, "unknown kind " .. tostring(kind)) end
    local x, y, z = tonumber(args["x"]), tonumber(args["y"]), tonumber(args["z"])
    if not x or not y or not z then return reject(player, "bad position") end
    x, y, z = math.floor(x), math.floor(y), math.floor(z)
    if math.abs(x - player:getX()) > MAX_DIST or math.abs(y - player:getY()) > MAX_DIST then return reject(player, "too far") end
    if not getCell():getGridSquare(x, y, z) then return reject(player, "square not loaded") end
    local zed = KnoxVariantId.spawn(x, y, z, kind, nil)
    print(LOG .. "spawned kind=" .. kind .. " by=" .. tostring(player:getUsername()) .. " at " .. x .. "," .. y .. "," .. z
        .. " ok=" .. tostring(zed ~= nil) .. " outfit=" .. tostring(KnoxVariantId.outfitOf(kind)))
end)
