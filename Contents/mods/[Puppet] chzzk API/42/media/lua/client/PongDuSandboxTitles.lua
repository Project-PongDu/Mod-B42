-- ═══════════════════════════════════════════════════════════════════════════
--  퐁듀 샌드박스 구분선 -> 제목 줄
--
--  퐁듀 탭의 구분선(PongDu.Divider_*, "_____ 특수좀비 소환 _____" 체크박스)을 화면에서 빼고,
--  바로 다음 설정 항목에 title 을 달아 바닐라 "표준 좀비 설정"과 같은 큰 제목 줄로 보이게 한다.
--   · 제목 = getText("Sandbox_Title_" .. title)  (ServerSettingsScreen / SandboxOptions createPanel)
--   · 제목 문구 = KO Sandbox.json 의 Sandbox_Title_PongDu_Divider_* . 키가 없는 구분선은 그대로 둔다
--   · 구분선 옵션 정의는 sandbox-options.txt 에 그대로 둔다(화면에서만 숨김, 저장값 영향 없음).
--     이 파일이 안 도는 곳(메인 메뉴에서 퐁듀가 꺼져 있을 때 등)에선 예전 체크박스 구분선이 보인다.
--
--  화면별 경로 (필드 스폰 애드온 PongDuFieldSpawnUI.lua 와 같은 방식):
--   · 메인 메뉴 서버 설정(ServerSettingsScreen Page3): 파일 내부 local SettingsTable 을 쓴다.
--     Page3:create 가 카테고리마다 listbox:addItem(name, { category = ... }) 를 패널 생성보다 먼저 부르고
--     category.pages 가 원본이라 ISScrollingListBox.addItem 을 감싼다.
--   · 새 게임 샌드박스(SandboxOptionsScreen): ServerSettingsScreen.getSandboxSettingsTable() 복사본 -> 감싼다.
--   · 인게임 관리자 샌드박스(ISServerSandboxOptionsUI): 바닐라가 제목 줄을 그리지 않는다.
--     구분선을 빼면 구역 구분이 사라지므로 이 화면에선 바꾸지 않는다(createChildren 동안 표시).
-- ═══════════════════════════════════════════════════════════════════════════
require "OptionScreens/ServerSettingsScreen"
require "ISUI/ISScrollingListBox"
require "ISUI/AdminPanel/ISServerSandboxOptionsUI"

local LOG = "[PongDu][SandboxTitles] "
local PREFIX = "PongDu.Divider_"
local _inAdmin = false

local function titleKeyOf(name)
    -- "PongDu.Divider_Mutant" -> "PongDu_Divider_Mutant" (번역 키 Sandbox_Title_PongDu_Divider_Mutant)
    return (string.gsub(name, "%.", "_"))
end

local function hasTitleText(key)
    return getTextOrNull("Sandbox_Title_" .. key) ~= nil
end

-- 반환: 바꾼 구분선 수
local function convert(pages)
    if type(pages) ~= "table" then return 0 end
    local n = 0
    for _, page in pairs(pages) do
        local s = type(page) == "table" and page.settings or nil
        if type(s) == "table" then
            local out, pending = {}, nil
            local changed = false
            for i = 1, #s do
                local e = s[i]
                local name = type(e) == "table" and e.name or nil
                local isDivider = name and string.sub(name, 1, string.len(PREFIX)) == PREFIX
                local key = isDivider and titleKeyOf(name) or nil
                if isDivider and hasTitleText(key) then
                    pending = key          -- 다음 항목에 단다 (구분선이 연달아 있으면 마지막 것)
                    changed = true
                    n = n + 1
                else
                    if pending and type(e) == "table" and not e.title then e.title = pending end
                    pending = nil
                    out[#out + 1] = e
                end
            end
            if changed then
                for i = #s, 1, -1 do s[i] = nil end
                for i = 1, #out do s[i] = out[i] end
            end
        end
    end
    return n
end

local function safeConvert(pages, where)
    local ok, n = pcall(convert, pages)
    if not ok then
        print(LOG .. "convert failed (" .. where .. "): " .. tostring(n))
    elseif n > 0 then
        print(LOG .. "dividers -> titles " .. tostring(n) .. " (" .. where .. ")")
    end
end

-- 인게임 관리자 샌드박스: createChildren 동안은 바꾸지 않는다
if ISServerSandboxOptionsUI and ISServerSandboxOptionsUI.createChildren and not ISServerSandboxOptionsUI._pongduTitlesWrapped then
    local origCreate = ISServerSandboxOptionsUI.createChildren
    ISServerSandboxOptionsUI.createChildren = function(self, ...)
        _inAdmin = true
        local ok, res = pcall(origCreate, self, ...)
        _inAdmin = false
        if not ok then error(res) end
        return res
    end
    ISServerSandboxOptionsUI._pongduTitlesWrapped = true
end

-- 새 게임 샌드박스
if ServerSettingsScreen and ServerSettingsScreen.getSandboxSettingsTable and not ServerSettingsScreen._pongduTitlesWrapped then
    local orig = ServerSettingsScreen.getSandboxSettingsTable
    ServerSettingsScreen.getSandboxSettingsTable = function(...)
        local t = orig(...)
        if not _inAdmin then safeConvert(t, "sandbox table") end
        return t
    end
    ServerSettingsScreen._pongduTitlesWrapped = true
    print(LOG .. "sandbox table hook installed")
end

-- 메인 메뉴 서버 설정
if ISScrollingListBox and ISScrollingListBox.addItem and not ISScrollingListBox._pongduTitlesWrapped then
    local origAdd = ISScrollingListBox.addItem
    ISScrollingListBox.addItem = function(self, name, item, ...)
        if type(item) == "table" and type(item.category) == "table" and type(item.category.pages) == "table" then
            safeConvert(item.category.pages, "server settings")
        end
        return origAdd(self, name, item, ...)
    end
    ISScrollingListBox._pongduTitlesWrapped = true
    print(LOG .. "server settings hook installed")
end
