-- ═══════════════════════════════════════════════════════════════════════════
--  특수좀비 필드 스폰 - 샌드박스 화면 배치
--
--  이름표 체크박스 + 종류별 비중·체력을 바닐라 "좀비 설정" 페이지의 "표준 좀비 설정"과 "고급 좀비 설정" 사이에
--  "특수 좀비 설정" 제목을 달아 넣는다.
--   · 모드 옵션은 page = Zombie 로 그 페이지에 들어가지만 페이지 맨 끝에 붙는다
--     (ServerSettingsScreen.lua: page.settings 끝에 table.insert).
--   · 제목 = 설정 항목의 title 필드 -> getText("Sandbox_Title_" .. title)
--     (바닐라 ZombieLore.Speed / ZombieConfig.PopulationMultiplier 와 같은 방식).
--
--  화면별 경로:
--   · 메인 메뉴 서버 설정(호스트, ServerSettingsScreen Page3): 파일 내부 local SettingsTable 을 쓴다.
--     Page3:create 가 카테고리마다 self.listbox:addItem(name, { category = ... }) 를 패널 생성보다
--     먼저 부르고(listbox 는 바닐라 ISScrollingListBox) 그 category.pages 가 원본 테이블이라,
--     ISScrollingListBox.addItem 을 감싸 그때 배치를 바꾼다.
--   · 새 게임 샌드박스(SandboxOptionsScreen) / 인게임 관리자 샌드박스(ISServerSandboxOptionsUI):
--     ServerSettingsScreen.getSandboxSettingsTable() 복사본을 쓴다 -> 그 함수를 감싼다.
--     (관리자 샌드박스 화면은 바닐라가 제목 줄을 아예 안 그린다. 순서만 바뀐다)
--  배치만 바꾸고 값 저장에는 영향 없다. 두 번 불러도 결과가 같다.
-- ═══════════════════════════════════════════════════════════════════════════
require "OptionScreens/ServerSettingsScreen"
require "ISUI/ISScrollingListBox"
require "KnoxFieldSpawnDefaults"

local LOG = "[KnoxVariants][FieldSpawnUI] "
local TITLE = "KnoxVariants"                           -- Sandbox_Title_KnoxVariants
local BEFORE = "ZombieConfig.PopulationMultiplier"       -- "고급 좀비 설정" 첫 항목
local ORDER = {
    "KnoxVariants.NameTag",
    "KnoxVariants.Weight_Sprinter",
    "KnoxVariants.Weight_Banshee",
    "KnoxVariants.Weight_Brute",
    "KnoxVariants.Weight_Roach",
    "KnoxVariants.Weight_Tracer",
    "KnoxVariants.Weight_Slammer",
    "KnoxVariants.Weight_Rumbler",
    "KnoxVariants.Weight_Cultist",
    "KnoxVariants.Weight_Scorpia",
    "KnoxVariants.Health_Banshee",
    "KnoxVariants.Health_Brute",
    "KnoxVariants.Health_Roach",
    "KnoxVariants.Health_Tracer",
    "KnoxVariants.Health_Slammer",
    "KnoxVariants.Health_Rumbler",
    "KnoxVariants.Health_Cultist",
    "KnoxVariants.Health_Scorpia",
}
local OURS = {}
for i = 1, #ORDER do OURS[ORDER[i]] = true end

-- 새 게임 샌드박스의 스폰율 콤보에는 3 이 없어서 기본값이 "사용자 지정"으로 보인다 -> 항목을 하나 끼운다.
-- ("없음"(0) 바로 앞. 앞쪽 번호가 안 밀려서 바닐라 advancedCombo.default 는 그대로 맞다)
local RATE_OPTION = "ZombieLore.SprinterPercentage"
local RATE_LABEL = "Sandbox_KnoxVariants_RateDefault"
local function addRateChoice(e)
    local values = type(e.advancedCombo) == "table" and e.advancedCombo.values or nil
    if type(values) ~= "table" then return end
    for i = 1, #values do
        if values[i].name == RATE_LABEL then return end
    end
    table.insert(values, math.max(#values, 1), { name = RATE_LABEL, text = tostring(KnoxFieldSpawnDefaults.RATE) })
end

-- 반환: 옮긴 항목 수
local function arrange(pages)
    if type(pages) ~= "table" then return 0 end
    local moved = 0
    for _, page in pairs(pages) do
        local s = type(page) == "table" and page.settings or nil
        if type(s) == "table" then
            local found, rest, nFound, beforeAt = {}, {}, 0, nil
            for i = 1, #s do
                local e = s[i]
                local name = type(e) == "table" and e.name or nil
                if name == RATE_OPTION then addRateChoice(e) end
                if name and OURS[name] then
                    found[name] = e
                    nFound = nFound + 1
                else
                    rest[#rest + 1] = e
                    if name == BEFORE then beforeAt = #rest end
                end
            end
            if nFound > 0 then
                local mine, first = {}, true
                for i = 1, #ORDER do
                    local e = found[ORDER[i]]
                    if e then
                        if first then e.title = TITLE else e.title = nil end
                        first = false
                        mine[#mine + 1] = e
                    end
                end
                local at = beforeAt or (#rest + 1)   -- 고급 설정을 못 찾으면 페이지 끝
                local out = {}
                for i = 1, at - 1 do out[#out + 1] = rest[i] end
                for i = 1, #mine do out[#out + 1] = mine[i] end
                for i = at, #rest do out[#out + 1] = rest[i] end
                for i = #s, 1, -1 do s[i] = nil end
                for i = 1, #out do s[i] = out[i] end
                moved = moved + #mine
            end
        end
    end
    return moved
end

local function safeArrange(pages, where)
    local ok, n = pcall(arrange, pages)
    if not ok then
        print(LOG .. "arrange failed (" .. where .. "): " .. tostring(n))
    elseif n > 0 then
        print(LOG .. "arranged " .. tostring(n) .. " options (" .. where .. ")")
    end
end

-- 새 게임 / 인게임 관리자 샌드박스
if ServerSettingsScreen and ServerSettingsScreen.getSandboxSettingsTable and not ServerSettingsScreen._knoxFieldSpawnWrapped then
    local orig = ServerSettingsScreen.getSandboxSettingsTable
    ServerSettingsScreen.getSandboxSettingsTable = function(...)
        local t = orig(...)
        safeArrange(t, "sandbox table")
        return t
    end
    ServerSettingsScreen._knoxFieldSpawnWrapped = true
    print(LOG .. "sandbox table hook installed")
else
    print(LOG .. "ServerSettingsScreen.getSandboxSettingsTable missing - sandbox table hook skipped")
end

-- 메인 메뉴 서버 설정 (Page3:create -> listbox:addItem(category.name, { category = category }))
if ISScrollingListBox and ISScrollingListBox.addItem and not ISScrollingListBox._knoxFieldSpawnWrapped then
    local origAdd = ISScrollingListBox.addItem
    ISScrollingListBox.addItem = function(self, name, item, ...)
        if type(item) == "table" and type(item.category) == "table" and type(item.category.pages) == "table" then
            safeArrange(item.category.pages, "server settings")
        end
        return origAdd(self, name, item, ...)
    end
    ISScrollingListBox._knoxFieldSpawnWrapped = true
    print(LOG .. "server settings hook installed")
end

-- 새 서버 설정 만들기 (호스트): settings:resetToDefault() 가 자바에서 SandboxOptions 를 새로 만들어
-- shared/KnoxFieldSpawnDefaults.lua 의 훅을 안 거친다 -> 만든 직후 한 번 넣는다. 기존 서버 설정은 이 경로를 안 탄다.
if DefaultServerSettings and DefaultServerSettings.setDefaultsFromSingleplayer and not DefaultServerSettings._knoxFieldSpawnWrapped then
    local origDefaults = DefaultServerSettings.setDefaultsFromSingleplayer
    DefaultServerSettings.setDefaultsFromSingleplayer = function(self, settings, ...)
        origDefaults(self, settings, ...)
        KnoxFieldSpawnDefaults.apply(settings:getSandboxOptions(), "new server settings")
    end
    DefaultServerSettings._knoxFieldSpawnWrapped = true
    print(LOG .. "new server settings hook installed")
else
    print(LOG .. "DefaultServerSettings.setDefaultsFromSingleplayer missing - new server settings hook skipped")
end
