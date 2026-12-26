-- Project Viewpoint(워크샵 3809306528, 모드 id Viewpoint) 시점 판정과, 호환 모드(자바)와 주고받는 전역 표.
--
-- Viewpoint 는 자체 3D 렌더러로 1·3인칭을 그린다. 그동안에는
--   * 바닐라 아이소 렌더(IsoCell.render)를 건너뛰어 RenderOpaqueObjectsInWorld 가 발화하지 않고,
--   * isoToScreenX/Y·IsoUtils.XToScreen 으로 구한 화면 좌표가 3D 화면과 맞지 않으며,
--   * 의류 XML 의 m_Shader(확대·쥐 장판 셰이더)를 쓰지 않는다.
-- 그래서 이 모드의 2D 그림은 1·3인칭에서 그리지 않고, 진행(시간·판정)만 계속 돌린다.
-- 3D 그림은 별도 호환 모드의 자바 부분이 KnoxVariantsVP 표를 읽어 Viewpoint 패스 안에서 그린다. 호환 모드가 없으면 안 보일 뿐이다.
--
-- 공개 Lua API: Viewpoint.View.next() = "다음" 시점 이름.
--   "first" -> 지금 아이소 / "third" -> 지금 1인칭 / "isometric" -> 지금 3인칭. 전역 Viewpoint 가 없으면 항상 아이소.

KnoxVariantsView = KnoxVariantsView or {}
local M   = KnoxVariantsView
local LOG = "[KnoxVariants][View] "

-- 호환 모드와 주고받는 표. 값은 항상 새 표로 통째로 바꿔 넣는다 (자바가 다른 스레드에서 읽는다).
--   view   = "isometric" | "first" | "third"                      (이 파일)
--   rat    = { at = ms, n = 개수, list = { { x, y, h, r, g, b } } } 쥐 메시를 그릴 자리와 셰이더 값 (cultist_ratfield.lua)
--   tagAsk = { at = ms, n = 개수, list = { { id, x, y, z } } }      이름표를 띄울 좀비 자리 (variants.lua)
--   tagPos = { at = ms, [id] = { sx, sy } }                        자바가 채운다: 그 자리의 화면 좌표(UI 픽셀)
KnoxVariantsVP = KnoxVariantsVP or {}

local CHECK_MS = 250   -- 자바 호출 간격
local NEXT_TO_MODE = { first = "isometric", third = "first", isometric = "third" }
local _mode, _checkedAt = "isometric", nil

--- 현재 시점: "isometric" | "first" | "third"
function M.mode()
    local now = getTimestampMs()
    if _checkedAt and now - _checkedAt < CHECK_MS then return _mode end
    _checkedAt = now
    local api = Viewpoint and Viewpoint.View
    local mode, nxt = "isometric", "none"
    if api and api.next then
        local ok, v = pcall(api.next)
        if ok and v then
            nxt = tostring(v)
            mode = NEXT_TO_MODE[nxt] or "isometric"
        else
            nxt = "error"
        end
    end
    if mode ~= _mode then
        print(LOG .. "view " .. _mode .. " -> " .. mode .. " (next=" .. nxt .. ")")
        _mode = mode
        KnoxVariantsVP.view = mode
    end
    return _mode
end

--- 1·3인칭(Viewpoint 3D 시점)이면 true
function M.isPerspective()
    return M.mode() ~= "isometric"
end

return M
