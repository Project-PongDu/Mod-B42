-- PongDuRisenOutfit.lua : 강령술로 일어난 좀비를 서버의 실제 복장대로 그린다 (MP 클라 전용)
--
-- 클라는 부활 좀비를 옷 ID 로 아웃핏 전체를 입혀 그린다(wasFakeDead 미동기화 -> ModelManager.dressInRandomOutfit).
-- 서버(PongDuRisenOutfitServer.lua)가 보낸 '실제로 남은 옷·부착 아이템' 목록에 없는 것만 뺀다.
-- 같은 옷 ID 시드로 입히므로 남은 옷의 색·텍스처·속옷은 서버와 같다 -> 빼기만 하면 일치한다.
--
-- 적용 시점: 클라가 옷을 다 입힌 뒤(isPersistentOutfitInit). 그 전에 빼면 입히면서 다시 채워진다.
-- 객체 재사용(resetForReuse)은 modData 와 옷을 같이 지우고 다시 입히므로 표시가 지워져 다시 뺀다.
-- 같은 zid 가 다른 좀비에 재사용될 수 있어 옷 ID 까지 같을 때만 적용한다.

if not isClient() then return end

local LOG     = "[PongDu][RisenOutfit] "
local MODULE  = "PongDuRiseUp"
local SCAN_MS = 200
local APPLIED = "PongDuRisenStripped"

local _cache = {}     -- [zid] = { pid, worn = set, att = set, nWorn, nAtt }
local _n     = 0
local _last  = 0

local function toSet(list)
    local s, n = {}, 0
    if type(list) == "table" then
        for _, v in pairs(list) do
            if type(v) == "string" then
                s[v] = true
                n = n + 1
            end
        end
    end
    return s, n
end

Events.OnServerCommand.Add(function(module, command, args)
    if module ~= MODULE or type(args) ~= "table" then return end
    if command == "RisenWorn" then
        local zid = tonumber(args["zid"])
        if not zid then return end
        local worn, nWorn = toSet(args["worn"])
        local att, nAtt = toSet(args["att"])
        if not _cache[zid] then _n = _n + 1 end
        local vis = {}
        if type(args["vis"]) == "table" then
            for _, e in pairs(args["vis"]) do
                if type(e) == "table" and type(e["n"]) == "string" then vis[#vis + 1] = e end
            end
        end
        local attl = {}
        if type(args["attl"]) == "table" then
            for _, e in pairs(args["attl"]) do
                if type(e) == "table" and type(e["t"]) == "string" and type(e["l"]) == "string" then attl[#attl + 1] = e end
            end
        end
        _cache[zid] = { pid = tonumber(args["pid"]), worn = worn, att = att, vis = vis, attl = attl,
            hair = type(args["hair"]) == "table" and args["hair"] or nil,
            nWorn = nWorn, nAtt = nAtt }
        print(LOG .. "worn received zid=" .. tostring(zid) .. " worn=" .. nWorn .. " att=" .. nAtt)
    elseif command == "RisenClear" then
        local zid = tonumber(args["zid"])
        if zid and _cache[zid] then
            _cache[zid] = nil
            _n = _n - 1
        end
    end
end)

-- 서버가 보낸 겉모습(색·무늬)을 넣는다
local function paint(v, e)
    if type(e["c"]) == "string" then v:setTint(ImmutableColor.decode(e["c"])) end
    if tonumber(e["h"]) then v:setHue(tonumber(e["h"])) end
    if tonumber(e["bt"]) then v:setBaseTexture(tonumber(e["bt"])) end
    if tonumber(e["tc"]) then v:setTextureChoice(tonumber(e["tc"])) end
end

local function applyHair(z, h)
    local hv = z:getHumanVisual()
    if type(h["h"]) == "string" then hv:setHairModel(h["h"]) end
    if type(h["b"]) == "string" and not z:isFemale() then hv:setBeardModel(h["b"]) end
    if type(h["c"]) == "string" then
        hv:setHairColor(ImmutableColor.decode(h["c"]))
        hv:setBeardColor(ImmutableColor.decode(h["c"]))
    end
end

local function apply(z, zid, rec)
    local removed = {}
    -- 옷: 이 좀비는 착용 아이템 모드가 아니라 getItemVisuals() 가 실제 그리기 목록을 그대로 돌려준다.
    -- 지울 때는 객체로 지운다(remove(Object)). 숫자 인덱스는 Kahlua 가 Double 로 넘겨 remove(int) 가 안 잡힌다.
    local iv = z:getItemVisuals()
    local dropV = {}
    if iv then
        for i = 0, iv:size() - 1 do
            local v = iv:get(i)
            local name = v and v:getClothingItemName()
            if v and not (name and rec.worn[name]) then dropV[#dropV + 1] = v end
        end
        for _, v in ipairs(dropV) do
            removed[#removed + 1] = tostring(v:getClothingItemName())
            iv:remove(v)
        end
    end
    -- 부착 아이템(허리 진압봉 등): 클라는 옷을 입히며 AttachedWeaponDefinitions 로 다시 붙인다.
    local ai = z:getAttachedItems()
    local dropA = {}
    if ai then
        for i = 0, ai:size() - 1 do
            local it = ai:getItemByIndex(i)
            if it and not rec.att[it:getFullType()] then dropA[#dropA + 1] = it end
        end
        for _, it in ipairs(dropA) do
            removed[#removed + 1] = tostring(it:getFullType())
            ai:remove(it)
        end
    end
    -- 서버 좀비가 입고 있는데 클라가 옷 ID 로 못 입힌 옷(부활 아웃핏에 없는 바닐라 옷)을 서버 겉모습 그대로 덧입힌다.
    local added, painted = {}, 0
    if iv and rec.vis then
        local have = {}
        for i = 0, iv:size() - 1 do
            local v = iv:get(i)
            local name = v and v:getClothingItemName()
            if name then have[name] = v end
        end
        for _, e in ipairs(rec.vis) do
            if have[e["n"]] then
                -- 부활 아웃핏으로 이미 입었다: 종류는 같아도 색은 따로 뽑혔으므로 서버 겉모습으로 맞춘다
                local ok, err = pcall(paint, have[e["n"]], e)
                if ok then
                    painted = painted + 1
                else
                    print(LOG .. "paint failed zid=" .. tostring(zid) .. " item=" .. tostring(e["n"]) .. " err=" .. tostring(err))
                end
            else
                local ok, err = pcall(function()
                    local v = ItemVisual.new()
                    v:setItemType(e["t"])
                    v:setClothingItemName(e["n"])
                    paint(v, e)
                    iv:add(v)
                end)
                if ok then
                    have[e["n"]] = nil   -- 새로 넣은 것은 이미 칠했다
                    added[#added + 1] = tostring(e["n"])
                else
                    print(LOG .. "add visual failed zid=" .. tostring(zid) .. " item=" .. tostring(e["n"]) .. " err=" .. tostring(err))
                end
            end
        end
    end
    -- 부착물(몸에 박힌 무기·허리 진압봉 등): 서버 좀비에 붙어 있는데 클라에 없는 것을 같은 위치에 붙인다.
    if rec.attl then
        for _, e in ipairs(rec.attl) do
            local cur = z:getAttachedItem(e["l"])
            if not (cur and cur:getFullType() == e["t"]) then
                local ok, err = pcall(function()
                    local it = instanceItem(e["t"])
                    if not it then error("no item script") end
                    z:setAttachedItem(e["l"], it)
                end)
                if ok then
                    added[#added + 1] = e["l"] .. "=" .. e["t"]
                else
                    print(LOG .. "attach failed zid=" .. tostring(zid) .. " item=" .. tostring(e["t"])
                        .. " location=" .. tostring(e["l"]) .. " err=" .. tostring(err))
                end
            end
        end
    end
    if rec.hair then
        local ok, err = pcall(applyHair, z, rec.hair)
        if not ok then print(LOG .. "hair failed zid=" .. tostring(zid) .. " err=" .. tostring(err)) end
    end
    if #removed > 0 or #added > 0 or painted > 0 or rec.hair then z:resetModel() end
    print(LOG .. "stripped zid=" .. tostring(zid) .. " removed=" .. #removed
        .. " added=" .. #added .. " painted=" .. painted
        .. " keptWorn=" .. tostring(rec.nWorn) .. " keptAtt=" .. tostring(rec.nAtt)
        .. (#removed > 0 and (" items=" .. table.concat(removed, ",")) or "")
        .. (#added > 0 and (" addedItems=" .. table.concat(added, ",")) or ""))
end

Events.OnTick.Add(function()
    if _n <= 0 then return end
    local now = getTimestampMs()
    if now - _last < SCAN_MS then return end
    _last = now
    local cell = getCell()
    if not cell then return end
    local zl = cell:getZombieList()
    if not zl then return end
    for i = 0, zl:size() - 1 do
        local z = zl:get(i)
        if z and not z:isDead() then
            local zid = z:getOnlineID()
            local rec = _cache[zid]
            if rec then
                local md = z:getModData()
                if not md[APPLIED] and not z:isUsingWornItems() and z:isPersistentOutfitInit() then
                    md[APPLIED] = true
                    local pid = z:getPersistentOutfitID()
                    if rec.pid and rec.pid ~= pid then
                        print(LOG .. "skip zid=" .. tostring(zid) .. " pid mismatch server=" .. tostring(rec.pid)
                            .. " client=" .. tostring(pid))
                    else
                        apply(z, zid, rec)
                    end
                end
            end
        end
    end
end)

-- 접속 직후: 이미 살아 있는 부활 좀비 목록을 서버에서 받는다.
Events.OnGameStart.Add(function()
    sendClientCommand(MODULE, "RisenSync", {})
end)
