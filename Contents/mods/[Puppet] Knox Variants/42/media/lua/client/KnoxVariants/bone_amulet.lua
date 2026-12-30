-- bone_amulet.lua : 뼈 부적 목걸이가 발동했을 때의 소리와 혼잣말 (판정·효과는 server/KnoxBoneAmuletServer.lua)
--
-- MP 는 서버가 "Proc" 을 방송하고 클라마다 그 플레이어에게서 소리를 낸다. 혼잣말은 본인 화면에서만 한다
-- (번역은 클라 몫이라 서버는 종류만 보낸다). SP 는 서버 파일이 KnoxBoneAmuletFx.play 를 직접 부른다.
-- playSound 는 다른 클라에 다시 방송하므로 playSoundImpl 만 쓴다.

KnoxBoneAmuletFx = {}

local LOG = "[KnoxVariants][BoneAmulet] "
local NET = "KnoxBoneAmulet"

local SOUND = {
    fracture = "KnoxBoneAmulet_Snap",
    fall     = "KnoxBoneAmulet_Shatter",
}

local function lineKey(kind, left)
    if kind == "fall" then return "IGUI_KnoxBoneAmulet_Say_Fall" end
    if left <= 0 then return "IGUI_KnoxBoneAmulet_Say_FractureLast" end
    return "IGUI_KnoxBoneAmulet_Say_Fracture"
end

-- kind: "fracture"(송곳니 1개 소모) / "fall"(추락 무효, 전부 소모). left: 남은 송곳니 수
function KnoxBoneAmuletFx.play(player, kind, left)
    local sound = SOUND[kind]
    if not player or not sound then
        print(LOG .. "fx skipped player=" .. tostring(player) .. " kind=" .. tostring(kind))
        return
    end
    player:getEmitter():playSoundImpl(sound, nil)
    local isLocal = player:isLocalPlayer()
    if isLocal then player:Say(getText(lineKey(kind, left or 0))) end
    print(LOG .. "fx player=" .. tostring(player:getUsername()) .. " kind=" .. kind .. " left=" .. tostring(left)
        .. " local=" .. tostring(isLocal))
end

Events.OnServerCommand.Add(function(module, command, args)
    if module ~= NET or command ~= "Proc" then return end
    local player = args and getPlayerByOnlineID(args.id)
    if not player then return end   -- 이 클라가 모르는(멀리 있는) 플레이어
    KnoxBoneAmuletFx.play(player, args.kind, args.left)
end)
