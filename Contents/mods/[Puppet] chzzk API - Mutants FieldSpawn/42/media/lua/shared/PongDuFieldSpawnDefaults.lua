-- ═══════════════════════════════════════════════════════════════════════════
--  퐁듀 애드온: 특수좀비 필드 스폰 - "특수좀비 스폰율" 기본값 3%
--
--  스폰율은 바닐라 옵션 ZombieLore.SprinterPercentage 를 그대로 쓴다. 이 기본값은 바닐라 프리셋 파일
--  (media/lua/shared/Sandbox/Apocalypse.lua 등)에서 오고, 엔진이 게임 폴더에서 직접 읽어서
--  (SandboxOptions.loadGameFileInternal -> ZomboidFileSystem.getMediaFile) 모드 파일로 못 덮는다.
--  그래서 프리셋을 읽은 직후에 값을 넣는다.
--   · SandboxOptions.new()          새로 만든 옵션 묶음의 기본값과 값
--   · options:loadGameFile(preset)  바닐라 프리셋 전부. 사용자가 저장한 프리셋(loadPresetFile)은 안 건드린다
--   · getSandboxOptions()           기본값만 (툴팁 표시용). 전용 서버는 값도 넣는다 -> 이 뒤에 서버 설정
--     파일이 있으면 파일 값이 덮고(GameServer.doMinimumInit), 없으면 3 으로 새 파일이 만들어진다
--  이미 저장된 세이브·서버 설정 값은 바뀌지 않는다.
-- ═══════════════════════════════════════════════════════════════════════════
PongDuFieldSpawnDefaults = PongDuFieldSpawnDefaults or {}
local D = PongDuFieldSpawnDefaults

D.RATE = 3
D.OPTION = "ZombieLore.SprinterPercentage"

local LOG = "[PongDu][FieldSpawnDefaults] "

-- where 가 있으면 로그를 남긴다
function D.apply(options, where)
    local opt = options and options:getOptionByName(D.OPTION)
    if not opt then
        print(LOG .. "option missing: " .. D.OPTION .. " (" .. tostring(where) .. ")")
        return
    end
    local before = opt:getValue()
    opt:setValue(D.RATE)
    if where then
        print(LOG .. "spawn rate " .. tostring(before) .. " -> " .. tostring(opt:getValue()) .. " (" .. where .. ")")
    end
end

-- 기본값을 바꾼다. 엔진에 기본값만 바꾸는 함수가 없어서 값을 잠깐 넣고 굳힌다.
local function setDefault(options, keepValue)
    local opt = options:getOptionByName(D.OPTION)
    if not opt then
        print(LOG .. "option missing: " .. D.OPTION)
        return
    end
    local before = opt:getValue()
    opt:setValue(D.RATE)
    opt:setDefaultToCurrentValue()
    if keepValue then opt:setValue(before) end
end

local current = getSandboxOptions()
setDefault(current, not isServer())
print(LOG .. "default spawn rate=" .. tostring(D.RATE) .. " current="
    .. tostring(current:getOptionByName(D.OPTION):getValue()) .. " server=" .. tostring(isServer()))

if not SandboxOptions._pongduFieldSpawnWrapped then
    local origNew = SandboxOptions.new
    SandboxOptions.new = function()
        local options = origNew()
        setDefault(options, false)
        return options
    end
    SandboxOptions._pongduFieldSpawnWrapped = true
end

local mt = getmetatable(current)
local methods = mt and mt.__index
if methods and methods.loadGameFile then
    if not methods._pongduFieldSpawnWrapped then
        local origLoad = methods.loadGameFile
        methods.loadGameFile = function(self, presetName)
            local ok = origLoad(self, presetName)
            D.apply(self, "preset " .. tostring(presetName))
            return ok
        end
        methods._pongduFieldSpawnWrapped = true
        print(LOG .. "preset hook installed")
    end
else
    print(LOG .. "SandboxOptions.loadGameFile not found - preset hook skipped")
end
