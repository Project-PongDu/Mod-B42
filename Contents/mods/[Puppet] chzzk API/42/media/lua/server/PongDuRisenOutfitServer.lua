-- PongDuRisenOutfitServer.lua : 강령술로 일어난 좀비의 '실제 복장'을 클라에 알린다 (MP 서버 전용)
--
-- ── 문제 ────────────────────────────────────────────────────────────────────
-- 강령술은 시체를 fakeDead 경로로 일으킨다(server.lua markFakeDead). 서버 좀비는
-- IsoDeadBody.reanimate 에서 시체의 wornItems·attachedItems·인벤토리를 그대로 물려받고
-- wasFakeDead=true 가 된다 -> 루팅으로 빠진 옷은 서버 좀비에도 없다.
-- 그런데 wasFakeDead 는 패킷에 실리지 않아 클라는 이 좀비를 평범한 좀비로 보고
-- ModelManager.dressInRandomOutfit 에서 옷 ID(persistentOutfitID)로 아웃핏 전체를 다시 입힌다.
-- 결과: 루팅으로 벗겨진 시체가 클라 화면에선 다 입은 채로 일어나고, 죽이면 서버 시체(벗겨진 상태)가 나온다.
--
-- ── 해결 ────────────────────────────────────────────────────────────────────
-- 서버가 부활 좀비를 찾으면 실제로 입은 옷(ItemVisual 의 clothingItemName)과 허리 무기 등
-- 부착 아이템(fullType) 목록을 클라에 보낸다. 클라(PongDuRisenOutfit.lua)는 옷 ID 로 입힌 뒤
-- 목록에 없는 것만 뺀다. 클라·서버 모두 같은 옷 ID 시드(OutfitRNG)로 입히므로 남은 옷의
-- 종류·색·속옷은 서버와 같고, 클라는 '빼기'만 하면 된다.
--
-- ── 가상화 ────────────────────────────────────────────────────────────────
-- 부활 좀비가 가상화(주변 플레이어 이탈·서버 재시작)되면 엔진이 옷 ID 로 다시 입힌다. 이 목록은 지운다(RisenClear).
--   · 특좀: 옷 ID 가 부활 아웃핏(KnoxVariantRisenServer)이라 같은 모습으로 돌아온다. 엔진이 입힐 때 붙이는
--     무작위 속옷(UnderwearDefinition)만 아웃핏에 없으므로, 다시 만들어진 부활 특좀은 여기서 서버 옷에서
--     부활 아웃핏에 없는 것을 벗기고 그 목록을 클라에 보낸다(속옷이 다시 루팅되지 않게).
--   · 일반 좀비: 처음 복장으로 돌아온다(그대로 둠).

if isClient() then return end

local LOG     = "[PongDu][RisenOutfit] "
local MODULE  = "PongDuRiseUp"
local SCAN_MS = 250

local _sent     = {}      -- [onlineID] = { z = IsoZombie, pid, worn = {...}, att = {...} }
local _lastScan = 0
local _api      = nil     -- nil = 미확인, true = wasFakeDead() 사용 가능, false = 사용 불가(기능 끔)

-- wasFakeDead() 는 public 메서드라 Lua 노출이 정상이지만, 처음 한 번만 pcall 로 확인한다.
local function checkApi(z)
    local ok, v = pcall(function() return z:wasFakeDead() end)
    _api = ok and (v == true or v == false)
    print(LOG .. "wasFakeDead() callable=" .. tostring(_api))
end

-- 클라가 옷 ID 로 못 입히는 옷(부활 아웃핏에 없는 바닐라 옷)을 그대로 덧입힐 수 있게 겉모습 값을 같이 보낸다.
-- 색: 아이템 고유색(isCustomColor) > ItemVisual 착색. 클라는 ImmutableColor.decode("0xRRGGBB") 로 되살린다.
local HEX = "0123456789ABCDEF"
local function hex2(n)
    n = math.floor((tonumber(n) or 0) + 0.5)
    if n < 0 then n = 0 elseif n > 255 then n = 255 end
    local hi, lo = math.floor(n / 16), n - math.floor(n / 16) * 16
    return string.sub(HEX, hi + 1, hi + 1) .. string.sub(HEX, lo + 1, lo + 1)
end

local function visualOf(it, v, name)
    local e = { ["n"] = name, ["t"] = it:getFullType() }
    local r, g, b
    if it:isCustomColor() then
        r, g, b = it:getR() * 255, it:getG() * 255, it:getB() * 255
    else
        local c = v:getTint()
        if c then r, g, b = c:getRedInt(), c:getGreenInt(), c:getBlueInt() end
    end
    if r then e["c"] = "0x" .. hex2(r) .. hex2(g) .. hex2(b) end
    e["h"] = v:getHue()
    e["bt"] = v:getBaseTexture()
    e["tc"] = v:getTextureChoice()
    return e
end

local function collect(z)
    local worn, att, vis, attl = {}, {}, {}, {}
    if z:isUsingWornItems() then
        local wi = z:getWornItems()
        if wi then
            for i = 0, wi:size() - 1 do
                local it = wi:getItemByIndex(i)
                local v = it and it:getVisual()
                local name = v and v:getClothingItemName()
                if name then
                    worn[#worn + 1] = name
                    vis[#vis + 1] = visualOf(it, v, name)
                end
            end
        end
    else
        -- 다시 만들어진 좀비: 옷은 itemVisuals 에 있다 (착용 아이템 모드가 아니면 실제 목록을 그대로 돌려준다)
        local iv = z:getItemVisuals()
        if iv then
            for i = 0, iv:size() - 1 do
                local v = iv:get(i)
                local name = v and v:getClothingItemName()
                if name then worn[#worn + 1] = name end
            end
        end
    end
    -- 부착물: 종류 목록(att, 클라가 다른 것을 뺄 때) + 위치·종류(attl, 클라가 빠진 것을 붙일 때)
    local ai = z:getAttachedItems()
    if ai then
        for i = 0, ai:size() - 1 do
            local a = ai:get(i)
            local it = a and a:getItem()
            if it then
                att[#att + 1] = it:getFullType()
                attl[#attl + 1] = { ["t"] = it:getFullType(), ["l"] = a:getLocation() }
            end
        end
    end
    return worn, att, vis, attl
end

-- 다시 만들어진 부활 특좀: 부활 아웃핏에 없는 옷(엔진이 붙인 무작위 속옷)을 서버에서 벗긴다.
-- 부활 아웃핏이 무엇을 입는지는 KnoxVariantId.risenClothing 이 안다. 지울 때는 객체로 지운다(remove(Object)).
local function stripRisenExtras(z)
    -- 서버는 좀비 옷을 늦게 입힐 수 있다(IsoZombie.DoZombieInventory: persistentOutfitInit 이 아니면 죽을 때 입힘).
    -- 그 전에 벗기면 죽을 때 다시 입혀 속옷이 생기므로 여기서 먼저 입힌다 (init=true 가 되어 다시 안 입힌다).
    if not z:isPersistentOutfitInit() then
        z:dressInPersistentOutfitID(z:getPersistentOutfitID())
    end
    local iv = z:getItemVisuals()
    local keep = KnoxVariantId.risenClothing(KnoxVariantId.slotOfPid(z:getPersistentOutfitID()))
    if not iv or not keep then return 0 end
    local drop = {}
    for i = 0, iv:size() - 1 do
        local v = iv:get(i)
        local name = v and v:getClothingItemName()
        if v and not (name and keep[name]) then drop[#drop + 1] = v end
    end
    for _, v in ipairs(drop) do iv:remove(v) end
    return #drop
end

-- 머리·수염. 옷 개수가 다른 아웃핏은 무작위가 달리 뽑혀 클라에서 머리 모양이 바뀌므로 서버 것을 보낸다
local function hairOf(z)
    local hv = z:getHumanVisual()
    local c = hv:getHairColor()
    return { ["h"] = hv:getHairModel(), ["b"] = hv:getBeardModel(),
        ["c"] = c and ("0x" .. hex2(c:getRedInt()) .. hex2(c:getGreenInt()) .. hex2(c:getBlueInt())) or nil }
end

local function payload(zid, rec)
    return { ["hair"] = rec.hair, ["zid"] = zid, ["pid"] = rec.pid, ["worn"] = rec.worn, ["att"] = rec.att, ["vis"] = rec.vis,
        ["attl"] = rec.attl }
end

local function scan()
    local cell = getCell()
    if not cell then return end
    local zeds = cell:getZombieList()
    if not zeds then return end
    local seen = {}
    for i = 0, zeds:size() - 1 do
        local z = zeds:get(i)
        if z and not z:isDead() then
            local zid = z:getOnlineID()
            local rec = _sent[zid]
            if rec and rec.z == z then
                seen[zid] = true
            elseif not z:isReanimatedPlayer() then          -- 좀비화 플레이어는 디스크립터 경로라 대상 아님
                if _api == nil then checkApi(z) end
                if not _api then return end
                local fake = z:wasFakeDead()
                local risenMutant = KnoxVariantId and KnoxVariantId.isRisenPid
                    and KnoxVariantId.isRisenPid(z:getPersistentOutfitID())
                if fake or risenMutant then
                    if risenMutant and not fake then
                        local n = stripRisenExtras(z)
                        print(LOG .. "reloaded risen mutant zid=" .. tostring(zid) .. " slot="
                            .. tostring(KnoxVariantId.slotOfPid(z:getPersistentOutfitID())) .. " extrasRemoved=" .. n)
                    end
                    local worn, att, vis, attl = collect(z)
                    rec = { z = z, pid = z:getPersistentOutfitID(), worn = worn, att = att, vis = vis, attl = attl }
                    if risenMutant then rec.hair = hairOf(z) end
                    _sent[zid] = rec
                    seen[zid] = true
                    sendServerCommand(MODULE, "RisenWorn", payload(zid, rec))
                    local kind = KnoxVariantId and KnoxVariantId.kindOf(z)
                    print(LOG .. "worn sent zid=" .. tostring(zid) .. " pid=" .. tostring(rec.pid)
                        .. " kind=" .. tostring(kind) .. " worn=" .. #worn .. " att=" .. #att)
                end
            end
        end
    end
    for zid, rec in pairs(_sent) do
        if not seen[zid] then
            _sent[zid] = nil
            sendServerCommand(MODULE, "RisenClear", { ["zid"] = zid })
            print(LOG .. "cleared zid=" .. tostring(zid) .. " (dead or unloaded)")
        end
    end
end

-- SP 는 한 객체를 같이 쓰므로(서버 좀비 = 화면 좀비) 어긋남이 없다. MP 서버에서만 돈다.
if isServer() then
    Events.OnTick.Add(function()
        if _api == false then return end
        local now = getTimestampMs()
        if now - _lastScan < SCAN_MS then return end
        _lastScan = now
        scan()
    end)

    -- 늦게 접속한 클라: 지금 살아 있는 부활 좀비 목록을 통째로 받는다.
    Events.OnClientCommand.Add(function(module, command, player, args)
        if module ~= MODULE or command ~= "RisenSync" or not player then return end
        local n = 0
        for zid, rec in pairs(_sent) do
            sendServerCommand(player, MODULE, "RisenWorn", payload(zid, rec))
            n = n + 1
        end
        print(LOG .. "sync sent to=" .. tostring(player:getUsername()) .. " entries=" .. n)
    end)
end
